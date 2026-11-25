# Afate2023/async_poll 交回报告

**Windows native 验收通过，8 项测试全过。** 模拟协议栈与 core TCP 回环在同一事件循环里连续完成 20 次，每次各有 3 秒超时。独立宿主模块也验证了在 `async fn main` 首次挂起前安装，以及同一循环重复安装。请求未附 `-o` 路径，报告保存在 `C:/cx/asynchost/report.md`。

## 已核实的事实

- 原版 core 的 `ExternalEventLoop` 满足混合 I/O 需求。主线程运行 poller 并在适配包的等待点阻塞。core 后台线程在 Windows 上取 IOCP 完成包，通过无引用计数操作的回调通知主线程。主线程仍由 core 分发完成事件、处理定时器并调度协程。Linux/macOS 的源代码路径为后台等待 epoll/kqueue 就绪、主线程取事件。core 在后台线程退出后调用外部 `terminate`。见[契约与源码行号](docs/contract.md)。
- native 的 `@async.now()` 和 core 定时器以 Unix 纪元墙钟毫秒计时。`@async_poll.now()` 用 Windows 的 `GetTickCount64` 或 Unix 的 `CLOCK_MONOTONIC`，与旧宿主 `async_rt` 的时钟来源对应。轮询器返回的是适配包时钟上的绝对毫秒期限，原点由平台决定。core 的相对超时和轮询期限共同决定最长等待时间。
- 在 MoonBit `0.1.20261104` 上，生成的测试驱动先启动运行时，再调度测试。首轮在测试体内安装时触发 core 的启动检查。最终测试在测试包的 `fn init` 安装，并用信号量串行执行用例，隔离测试期间的通知和期限。

## 公开接口

```moonbit
pub fn install() -> Unit raise
pub fn add_poller(() -> Int64?) -> Poller
pub fn Poller::remove(Self) -> Unit
pub fn IoWaiter::new() -> IoWaiter
pub async fn IoWaiter::wait(Self) -> Unit
pub fn IoWaiter::wake(Self) -> Unit
pub fn IoWaiter::has_waiters(Self) -> Bool
pub fn notify() -> Unit
pub fn now() -> Int64
```

调用方在注册轮询器前显式安装，时机为程序初始化或 `async fn main` 首次挂起前。轮询器、`IoWaiter` 和安装入口由调度线程使用。原生线程可调用 `afate_async_poll_notify(void)`，与 core 的外部唤醒回调共用同一个锁存入口。回调内新注册的轮询器在下一轮运行，退出时释放本轮运行的全部注册。

相比旧 `async_rt`，适配包以 core 的异步入口接管同步 `run` 的用途，轮询器生命周期以一次运行时为界。外部循环模式省去了普通模式的死锁检查。`IoWaiter.wake()` 向当前等待者广播并发出通知。取消中的等待会清理注册。若先广播、任务恢复前才取消，信号按 core `Cond` 的语义优先。若从 poller 通过其他方式直接使任务就绪，调用方需随后 `notify()`。 [生成接口](pkg.generated.mbti) · [迁移清单](docs/migration.md)

## 验证记录

| 验证 | 结果 |
|---|---|
| `moon check --target native --frozen -j 2` | 通过并生成公开接口。 [检查日志](evidence/native-check.log) |
| `moon test --target native --frozen -j 2 -v` | 8/8。覆盖注册移除、期限、等待前通知、另一原生线程通知、回调中注册、取消清理及广播、混合 TCP 回环、连续混合回环。 [全量测试日志](evidence/native-test.log) |
| 单独运行连续混合用例 | 20/20，每次新建随机端口的 `127.0.0.1` 监听并验证双向收发。 [逐次日志](evidence/mixed-20.log) |
| 独立宿主模块 | 在 `async fn main` 两次安装后，poller 成功唤醒等待任务。 [宿主验证日志](evidence/async-main.log) |

构建采用 BelowNormal 优先级和 Moon 双作业，Windows native 设置了指定的 `_CL_`。本地开始及结束时间使用台北时区，见[编译时刻](compile_times.log)。

## 推断与未验证项

Windows 回环结果表明，两个事件源可以在同一调度循环内相互等待并继续推进。迁移到真实 mtcp 与 S7 会话时，仍需验证两仓的端到端行为。Linux/macOS 的 C 等待实现及 core 的 epoll/kqueue 混合路径目前仅作源码核对。系统墙钟跳变和长期压力下的时序也未实测。
