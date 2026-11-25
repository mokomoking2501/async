# async 统一：架构 A/B 分析与接口契约（步骤 1 续）

来源：Codex gpt-6.2-sol 只读设计调研（2026-11-23），对照 async_rt、上游 v0.22.10、本机 core。**推荐 A**（host 恢复上游 OS I/O 后端 + 固件保留 rt_port，编译期按 target 选）。待 **Fable xhigh 复核**接口契约与 UAF 判定用例后定稿。`直读`=直接读到，`推断`=未完全证实。

---

**选 A。** `Afate2023/async` 共用任务、定时器和取消契约，固件保留 `rt_port`，host 接入 v0.22.10 的 OS I/O 层和配套 `core/async`。先判定 Windows 取消竞争，再决定是否改取消逻辑。B 需要重建 host 的 I/O 生命周期，改动和回归面更大。`async_unification_plan_20261123.md:19–34`，上游 `9466e659`。

下文 `EL` 指 `src/internal/event_loop`，上游路径默认 `v0.22.10`。

### 1. 改动面与风险
- **直读。** 上游 `EL/moon.pkg` 的 `targets` 按 native/wasm/js 选 MoonBit 文件；native 内 `#cfg(platform="windows")` 等分流，wasm 另有运行时分派；`native-stub` 列 C 源，`_WIN32`/`__linux__`/`__MACH__/BSD` 门控，MSVC 由 `#pragma comment` 链 `ws2_32.lib`。v0.22.10 主循环/调度器/时钟/部分 worker FFI 已接入 core。`EL/moon.pkg`、`EL/event_loop_{windows,unix}.mbt:16`、`EL/event_loop.wasm.mbt:24`、`EL/io_windows.c:17–24`、`9466e659`。
- **A，推断。** 恢复 `EL` 的 `io_*`/`event_bus*`/`network*`/`fs/process/stdio/thread_pool` 及调用方需要的 host 包，重写包导入；加 host 循环与调度器绑定，保留固件 `event_loop.mbt`/`timer.mbt`/`poller.mbt`/`rt_port.c`。重点核对 host 的 `curr_loop`、调度器、计时器、`IoResult` 布局与所锁 core 匹配，否则运行队列/完成分派错接。`9466e659`，上游 `EL/event_loop.mbt:61–115`，本仓 `EL/event_loop.mbt:22–39,196–218`。
- **B，推断。** 加 `rt_port_windows.c` 和 Unix port，扩 `rt_port` 的注册/唤醒/完成分派接口，并改 `event_loop.mbt`/`poller.mbt` 和 host I/O 适配层。现有 port 只管挂接/时钟/等待/通知；IOCP 完成、epoll/kqueue 就绪、worker 回传各有生命周期，统一轮询仍须处理取消与迟到完成，且触及固件共用循环。本仓 `EL/event_loop.mbt:50–88,196–218`，上游 `EL/io_unix.mbt:16–55`、`EL/iocp.c:33–78`。

### 2. A 的具体接法（推断）
在 MoonBit 生成 C **之前**选 host／固件配置（两者都 native，FreeRTOS 宏到板端编 C 才生效）。由构建驱动从同一份模块源暂存互斥的 `.mbt` 与包清单：
```moonbit
// host：只暂存 host 循环，恢复上游 OS #cfg
options(targets: { "loop_host.mbt": ["native"] },
  "native-stub": ["iocp.c","epoll.c","kqueue.c","io_windows.c","io_unix.c"])
// 固件：只暂存 rt 循环、poller、timer
options(targets: { "loop_rt.mbt": ["native"] }, "native-stub": ["rt_port.c"])
```
Windows native 生效 IOCP+Winsock，Linux native epoll，macOS/BSD kqueue；固件 native 选 rt_port，`coroutine/moon.pkg` 同步选本地调度器，依赖图排除 host core I/O/OS stub/链接库。首批范围 native。根包共用 `run(f)`，各配置绑自己的 `with_event_loop`；host 仓的 `async fn main`/`async test` 验证选路，必要时改同步入口 `@async.run`。`async_delta_20261123.md:31–32`，本仓 `src/integration.mbt:19–34`。
**固件验收。** EtherKit 保留通知槽 1，TLDR1 APU1 槽 0，HPM6E 当前构建显式列运行时与额外 C 输入需单独核对；三板先比生成 C、链接输入、映像，字节有差异再核板上时序。`EMBEDDED.md:56–66`、`moonbit_rzn2l/src/tooling/firmware_build/deps.mbt:74–151`、`moonbit_tldr1/tools/amp.mbtx:458–495`、`moonbit_hpm6e/src/tooling/cmd/hpm_build/moon_stage.mbt:108–128`。

### 3. 公共契约与后置条件
- **共用 API。** `run`、`now`/`sleep`/`Timer`、`platform`/`Platform`、`pause`、`Task`/`TaskGroup`、`all`/`any`/`retry`、`Mutex`/`Lazy`/`Queue`/`Semaphore`/`CondVar`。`Poller`/`IoWaiter`/ISR 通知与 host 的 `socket`/`fs`/`process` 属各平台扩展。`src/pkg.generated.mbti:12–133`。
- **共用取消。** 普通 `catch` 不捕当前任务取消，`defer/errdefer` 执行清理；`handle_cancellation` 返回 `Some`/`None` 或传播普通错误、取消标记保留；`protect_from_cancel` 区内可收尾、退出后下一个未保护取消点生效；`Task::wait` 遇被等任务取消抛 `WaitedTaskAlreadyCancelled`；超时触发子任务取消、等收尾后交付 `TimeoutError`/指定错误/`None`，外部取消继续传播；任务组退出前收齐所有子任务（含 `no_wait`）再逆序执行 `nocancel` 的 `add_defer`。`19f57c59`、`src/async.mbt:49–145`、`task.mbt:24–39`、`task_group.mbt:103–109,198–275`。
- **后端后置条件，推断。** 两端同一单调时基、每个等待只结算一次；固件退出等待时移除 waiter、归还阻塞计数；host 解除就绪等待且在内核/worker/完成分派都不再引用后释放缓冲与结果，迟到完成不唤醒下一次请求。`src/io_waiter.mbt:39–73`、`EL/event_loop.mbt:120–128`。

### 4. Windows UAF 判定试验
- **直读。** 两 tag 的 `return 0` 一致，`b30ddcb5` 加了“取包才更新状态”注释。**本机 core 在检查 `Waiting` 前读取 `result.event()`**。上游 `EL/io_windows.c:323–347`，`$MOON_HOME/lib/core/async/internal/event_loop/event_loop_windows.mbt:64–83`。
- **设计。** 本地命名管道 + 真实 IOCP。操作以 `ERROR_IO_PENDING` 提交，用屏障停住唯一取包者；对端完成 I/O、独立信号确认完成，再单步运行取消；记录 `CancelIoEx`/`GetOverlappedResult(FALSE)`/`NoWait|NeedWait`/释放意图，随后放行取包与分派，按请求 ID 核对同一完成包；断言在实际释放/解引用前拦截。**若真实路径出现 `NoWait` 且后续分派仍读取该对象 → 证实生命周期违约（UAF）；若只能在取包后命中 `NoWait` → 再查取包到分派间是否可运行取消。** 另测已分派与同步成功不投包；stub 验状态机、真实 IOCP 判可达性。上游 `EL/iocp.c:33–78`、`EL/io_windows.mbt:17–29,74–90`。

### 5. 并行交付（4 轨）
先定公共签名与 core 版本，再并行：**Windows 判定**（真实时序+生命周期证据）、**固件选路**（三板输入+映像对照）、**host 恢复**（Windows/Unix I/O、worker、关闭验收）、**共用契约**（两配置同跑超时/取消/任务组测试）。合流后按 Windows 判定决定修复或记录依据，再跑 host 全套。
