# async_rt 相对上游的增量清单（统一工程步骤 1）

来源：Codex gpt-6.2-sol 只读调研（2026-11-23），对照 `C:\cx\async-upstream` 的 v0.22.5/v0.22.10 与本仓 `async_rt`。主会话已抽查关键项：**io_windows 取消函数在 v0.22.5→v0.22.10 四个 tag 保持 `return 0`，v0.22.10 仅加注释**（见 §B、§关于 UAF）。`直读`=直接读到，`推断`=未完全证实。

## A｜async_rt 相对 v0.22.5
async_rt 自 v0.22.5 分叉、重写事件循环，沿用协程与内部 `timer.mbt`（与 v0.22.5 相同，依据 `e0c9afc`+该文件 tag→HEAD diff）。
- 新增 `rt_port.c`（挂接、单调时钟、等待、任务/ISR 通知；FreeRTOS 用索引通知，host 替身无唤醒源时中止）、`poller.mbt`（注册轮询器、取最近截止点）、`io_waiter.mbt`（`Poller`/`IoWaiter`，可取消等待+广播唤醒），另有循环测试、测试转换脚本、移植文档。依据 `e0c9afc f16cca2 9cb086d`。
- 删除 `io_{windows,unix}.{c,mbt}`、IOCP/epoll/kqueue、事件总线、线程池、Wasm/JS 循环，及 fs/socket/process/pipe/stdio/signal/http/tls/websocket/gzip/shell/raw_fd/os_error/js_async/external_loop_integration 等包、内部包、示例与测试程序。依据 `ab1c059 e0c9afc`。
- 改既有 `event_loop.mbt`（重写 `with_event_loop/run_forever/now`，新增 `suspend_io/notify/next_timeout`）、`integration.mbt`（加同步 `run`，去 `run_async_main/set_external_event_loop`）、`async.mbt`（放开 `platform/set_deadlock_handler` 目标门控）、`types.mbt`（加 `FreeRtos`）。依据 `eff526e e0c9afc f16cca2`。
- **合并冲突重点（推断）**：循环、入口、导出、两级 `moon.pkg` 是“双改”文件，与已删 host 文件有删改重叠。工作树未提交的 `#derive` 语法迁移与上游同向。

## B｜上游 v0.22.5 → v0.22.10
`git diff --stat v0.22.5 v0.22.10`：199 文件、+3447/−5174。大项 `thread_pool.c` −1683、`fs.c` ±748、锁测试 368、`event_loop.mbt` 359。host 后端保留；循环与调度器改为共享 `core/async` 状态；入口/hook/时钟/信号/timer ID 复用 core；OS 循环文件瘦身；worker FFI 改绑 `moonbit_rt_*`；文件 job 接入带 `parent` 的 `openat/removeat`；新增 `event_bus_remove(bus,fd)`。worker 保三态取消，Windows `wait_read_result` 加 `nocancel`，DNS 取消补释放。依据 `9466e659 0ae38cfb dfc9bdf1 81382593 89b91e4c 7e31482f`。

## C｜host 从 0.20.2 迁移（跨 0.22.0 breaking）
- `catch` 跳过取消、`is_cancellation_error` 恒假；删旧取消分支，`with_cancellation_handler`→`handle_cancellation`（`Some`=结果、`None`=取消，业务错误照抛）；等待已取消目标用 `WaitedTaskAlreadyCancelled`。依据 `19f57c59 cb27e65f`。
- `add_defer` 要 `nocancel`；`defer/errdefer` 审查可取消调用，优先同步清理，异步清理局部屏蔽并限时；组清理最后抛的错会盖原错；`return_immediately`→`async/noraise`。依据 `19f57c59 ebc21490 a1dbea1d`。
- `protect_from_cancel` 删 `resume_on_cancel`，屏蔽退出后取消标记仍在，依赖旧“立即退出”的代码要补取消检查点。依据 `3bd40f67 19f57c59`。
- 文件/重定向改 `create_mode/permission`（`write_file`/`redirect_to_file` 默认 `CreateOrTruncate`）；HTTP/WS 头键 `CaseInsensitiveString`、URI 去 IPv6 zone；Unix 信号退出按负值、全局取消信号用 core 的 `Signal`。依据 `097f93ca 48f72f76 26323152 a0515542 dfc9bdf1`。

## D｜测试夹具迁移范式
`with_timeout` 自身到期时外层仍可捕 `TimeoutError`、工作体收到取消。工作体内的取消观测改写（`record_cancel` 为同步）：
```moonbit
// 改写前
work() catch { e => { if @async.is_cancellation_error(e) { record_cancel() }; raise e } }
// 改写后
match @async.handle_cancellation(() => work()) { None => record_cancel(); Some(_) => () }
```
外层只断言预期超时、其余重抛（或 `with_timeout_opt` 断 `None`）；仅清理用 `defer`；长驻夹具任务设 `no_wait=true` 或显式停止；屏蔽只包有限清理，否则超时后可能挂在收尾。依据 `19f57c59`、`v0.22.10:src/with_timeout_test.mbt:65`、`src/async.mbt:98`、`src/task_group.mbt:236`。

## E｜backend 选择机制
上游用 `moon.pkg` 的 `targets` 选 native/wasm/js 文件；两份 OS 源都列入 native/wasm，内部 `#cfg` 再选平台与 FFI；Wasm 走宿主导入+运行时 OS 分派；C 由 `native-stub` 列入、平台宏门控；未用 `link` 选后端，MSVC 用 pragma 链 Winsock。依据 `v0.22.10:src/internal/event_loop/moon.pkg`、同目录 `io_windows.c:17`、`event_loop.wasm.mbt:24`。**推断**：host 与固件都用 native，同一公共入口下需由构建配置同时择一选入 MoonBit 实现与 C stub/链接输入；现有 FreeRTOS 宏只切 `rt_port.c` 内部分支。依据 `async_rt/EMBEDDED.md:56`。

## 关于 io_windows 取消 UAF（载重更正）
v0.22.10 在 `moonbitlang_async_cancel_io_result` 的 `return 0` 旁加注释，明说“OVERLAPPED 状态块只在完成包被消费时才更新，所以立即返回安全”。这否定了我们 issue 的“必有排队包”前提——**bug 存在性未定**。观测到的挂死对“无 bug/有 bug”两假设都成立、不能判别。定论需查权威 Windows IOCP 语义（`Internal` 在完成时还是消费时更新）+ 一条能稳定走到该分支的直接用例。放进步骤 2 第一步，配 Fable。定论前不改该段、不提上游。
