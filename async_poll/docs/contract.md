# 原版 core 的外部事件循环契约

**原版 core 支持在同一个调度循环里运行应用轮询器和真套接字。** core 继续拥有套接字和 OS 事件总线。应用提供主线程上的轮询与可跨线程唤醒的等待点。本文的 `core/` 和 `runtime/` 指本机 `C:/Users/afate/.moon/lib/` 下的目录。

- **安装与顺序**。native 的 `set_external_event_loop` 可在 `fn init` 中调用，或在 `async fn main` 的首次挂起前调用。core 先运行一轮就绪协程，再选定循环模式。外部模式此后每轮先调用一次 `poll`，随后处理 core 定时器、分发 OS 事件、调度协程。一次循环至多接受一个外部循环。 [integration.mbt:42–54](</C:/Users/afate/.moon/lib/core/async/integration.mbt:42>) · [event_loop.mbt:126–135](</C:/Users/afate/.moon/lib/core/async/internal/event_loop/event_loop.mbt:126>) · [event_loop.mbt:158–172](</C:/Users/afate/.moon/lib/core/async/internal/event_loop/event_loop.mbt:158>) · [event_loop.mbt:407–428](</C:/Users/afate/.moon/lib/core/async/internal/event_loop/event_loop.mbt:407>)
- **等待**。`Some(0)` 只检查就绪事件。`Some(t)` 的正数是最多等待的相对毫秒数，有事件就提早返回。`None` 表示可无限等待。core 有就绪协程时给零，否则用最近的 core 定时器计算相对值。应用可缩短等待以满足自身期限。轮询回调应保持轻量，以免推迟 core 的 I/O 分发。 [external_loop.mbt:26–48](</C:/Users/afate/.moon/lib/core/async/external_loop_integration/external_loop.mbt:26>) · [event_loop.mbt:322–332](</C:/Users/afate/.moon/lib/core/async/internal/event_loop/event_loop.mbt:322>)
- **I/O 与线程**。外部 `poll` 是主线程等待点。Windows 上 core 的后台等待线程阻塞取 IOCP 完成包。Linux/macOS 上该线程等待 epoll/kqueue 描述符就绪，主线程再以零超时取事件。core 统一分发并调度协程，应用轮询器无需访问这些描述符或完成包。 [event_bus.c:126–195](</C:/Users/afate/.moon/lib/runtime/event_bus.c:126>) · [event_bus.c:337–370](</C:/Users/afate/.moon/lib/runtime/event_bus.c:337>) · [iocp.c:48](</C:/Users/afate/.moon/lib/runtime/iocp.c:48>) · [epoll.c:88](</C:/Users/afate/.moon/lib/runtime/epoll.c:88>) · [kqueue.c:125](</C:/Users/afate/.moon/lib/runtime/kqueue.c:125>)
- **唤醒与退出**。`get_wakeup_callback_for_foreign_thread` 交给 core 的后台等待线程。回调只能直接调用 C FFI，且 C 不能操作 MoonBit 引用计数。唤醒必须锁存，即使发出时主线程尚未进入等待。core 在主循环清理并停止、汇合后台线程之后调用外部 `terminate`。外部模式没有普通循环中的死锁检查。 [external_loop.mbt:50–77](</C:/Users/afate/.moon/lib/core/async/external_loop_integration/external_loop.mbt:50>) · [event_loop.mbt:165–172](</C:/Users/afate/.moon/lib/core/async/internal/event_loop/event_loop.mbt:165>) · [event_loop.mbt:371–428](</C:/Users/afate/.moon/lib/core/async/internal/event_loop/event_loop.mbt:371>) · [event_bus.c:281–326](</C:/Users/afate/.moon/lib/runtime/event_bus.c:281>)
- **时钟**。native 的 `@async.now()` 通过 `@env.now()` 取 Unix 纪元墙钟毫秒，core 的定时器也用这个时钟。适配包另提供 `@async_poll.now()` 单调毫秒。轮询器的绝对期限用适配包时钟，core 传入的相对等待值按单调时钟扣除回调耗时后参与比较。 [event_loop.mbt:203–208](</C:/Users/afate/.moon/lib/core/async/internal/event_loop/event_loop.mbt:203>) · [timer.mbt:27–36](</C:/Users/afate/.moon/lib/core/async/internal/event_loop/timer.mbt:27>) · [env.c:802](</C:/Users/afate/.moon/lib/runtime/env.c:802>) · [env.c:835](</C:/Users/afate/.moon/lib/runtime/env.c:835>)

本机 MoonBit 的生成测试驱动先启动事件循环，再通过任务组并发执行 `async test`。测试应在测试包的 `fn init` 中安装，测试体内安装已经过了 core 的截止点。 [生成的测试驱动:484–500](../_build/native/debug/test/__generated_driver_for_blackbox_test.mbt#L484)

## 分叉 core

分叉保留同一 trait 和安装时机。调度器每轮执行就绪协程后调用 `poll`，外部循环负责把 core 的相对等待上限与轮询器期限合并。没有后台等待线程，驱动先发布事件，再调用 C 唤醒入口。

`wake.c` 在定义 `COREFORK_HPM6E`、`RZN2L_FREERTOS_TARGET`、`ASYNC_RT_FREERTOS` 或 `COREFORK_RT_PORT` 时复用分叉的 rt 端口。构建器将该文件与端口各编译、链接一次。Windows native 分叉验证用 `CL=/DCOREFORK_RT_PORT=1`，并用 MSVC 的 `LINK` 环境变量将单独编译的端口对象加入链接。原版 core 使用宿主分支。

此时 `@async_poll.now()`、`@async.now()` 与定时器使用同一个单调时钟。`notify()` 和 `afate_async_poll_notify` 向端口发出任务通知。FreeRTOS 的中断走 C 入口 `async_rt_notify_from_isr` 或 `moonbit_corefork_rt_notify_from_isr`，两者使用同一任务通知槽。

## 测试入口

从模块根运行 `moon test --target native --frozen -j 2`，覆盖可在两种 core 上运行的六项用例。使用原版 core 时，从 `tests/host` 的本地工作区运行同一命令并加 `-p local/async_poll_host_tests`，覆盖 TCP 回环与二十次连续混合回环。
