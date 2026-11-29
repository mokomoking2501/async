# async 写法定稿（2026-11-29）

async 统一三步已合入：分叉 core 与 async_poll 入库（async_rt a612020、215e9b3、174ebe3），使用方切换
（netstack 8c49403、s7plus fbc9f2a、moonbit_tldr1 6a713aa、moonbit_rzn2l 3719ce0），删旧 `Afate2023/async`（async_rt 537b650，
根仓库指针 6711875）。下面是以后新写与迁移代码的统一写法。逐项改法与调用点见 `netstack/docs/async_migration.md`、
`async_rt/async_poll/docs/migration.md`，`async_poll` 的契约见 `async_poll/docs/contract.md`。

## 依赖

- 宿主与固件都用工具链的 `moonbitlang/core/async`（及 `io`、`socket`、`aqueue` 等子包）。上游 `moonbitlang/async` 只留给尚未迁移的
  宿主工具，新代码不再引入；旧 `Afate2023/async` 已删除。
- 要轮询器、跨线程/中断唤醒或单调时钟时，`moon.mod` 加 `"Afate2023/async_poll@0.1.0"`，包里导入 `"Afate2023/async_poll"`。
  工作区 `moon.work` 要同时列 `async_rt/async_poll`（模块不在 async_rt 根模块里）。
- `options("allow-experimental-packages": [ ... ])` 逐个列出用到的 core async 包，如 `"moonbitlang/core/async"`、
  `"moonbitlang/core/async/io"`；不写 `true`。

## 入口与安装

- 程序：`async fn main`，或同步入口里 `@async.run_async_main(async fn() { ... })`。固件世界的同步入口要把循环内的错误交回板级调用方时，
  在闭包里 catch 后存到外部 `Ref`，循环结束再 raise（见 net_world 的 `run_event_loop`）。
- `@async_poll.install()` 在首次挂起、首次 `add_poller` 之前调用；固件在 `run_async_main` 闭包的第一行。
- 库不自己安装，由调用方安装；资源的 `start`/`stop` 在同一次循环内配对（`net.start(); defer net.stop()`）。
- 测试：每个测试包（白盒、黑盒各算一个）各放一个 `fn init { try! @async_poll.install() }`，同包多个测试文件共用这一处；
  测试体内再安装已过了 core 的截止点。异步测试会并发跑，依赖独占虚拟链路或静默时段的用例用共享 `@async.Semaphore(1)` 串行。

## 任务、超时、取消

- `@async.with_task_group(async fn(group) { ... })`：core 的 `TaskGroup` 无泛型，回调返回 `Unit`。需要结果用 `spawn` 返回的
  `Task[T].wait()`，或写组外变量；参数类型写 `@async.TaskGroup`，不再有 `TaskGroup[X]`；`return_immediately()` 不带参数。
- `@async.with_timeout(ms, f)`、`with_timeout_opt(ms, f)`、`sleep(ms)`、`pause()` 与上游同名同义，参数是相对毫秒。
- `@async.is_being_cancelled()` 在 core 里仍有，可继续用它区分取消与出错。

## 时钟

- 协议期限、耗时、轮询器的绝对期限一律用 `@async_poll.now()`：单调毫秒。宿主 Windows 为 `GetTickCount64`（开机起），
  Linux/macOS 为 `CLOCK_MONOTONIC`，固件为 rt 端口时钟。不需要 `install()` 就能读。
- `@async.now()` 在宿主是 Unix 纪元墙钟毫秒（会被校时改动），只用于要日历时间的地方；在固件分叉里它与 `@async_poll.now()` 同源。
- 只为单调钟而不用轮询器的宿主代码，也引入 async_poll 取 `now()`：不要再用 `@env.now()` 算期限（墙钟，且有 32 位回绕问题，
  见 moonbit-docs #1338）。同一功能里注入的测试时钟与生产时钟用同一个函数（如口令拒绝窗口），便于对齐。

## 读写与队列

- 读：`read_into(buf)`（返回本次长度，0 表示对端关闭）；整块用 `read_exactly(n)`；`read()` 返回 `Bytes?`，`None` 为 EOF。
  “读到 0 字节 = 对端关闭”的约定照旧，用 `read_into` 写。
- 写：`write(bytes[:])`，传视图；`write` 负责写完。
- 套接字：宿主用 `@socket.Tcp`、`TcpServer`、`Addr`（core/async/socket，名字与上游相同）；板上用 netstack 的 netsock。
- 队列：`@aqueue.Queue[T](kind=Unbounded)`。

## 轮询与唤醒

- `@async_poll.add_poller(fn() { ...; Some(下一期限) 或 None })` 返回 `Poller`，用 `remove()` 摘除。
- `IoWaiter::new()` / `wait()` / `wake()`：`wake()` 已经通知事件循环。别的途径让协程就绪时，随后调用 `@async_poll.notify()`。
- 原生线程发通知走 C 入口 `afate_async_poll_notify`；FreeRTOS 中断走 `async_rt_notify_from_isr`。
