# async 架构决策复核意见（Fable，2026-11-24）

来源：Fable xhigh 只读复核（会话 af722266），对照 async_rt 分叉、上游 v0.22.10、本机 core。喂给它的是 Codex 的 A/B 分析（`async_arch_decision_20261123.md`）、增量清单（`async_delta_20261123.md`）、总方案（`async_unification_plan_20261123.md`）。标"推断/未证实"的无实证，其余为直读源码。主会话已抽查坐实两条载重事实（见文末）。**本复核促成 2026-11-24 的 A2 决策**（见 `async_unification_plan_20261123.md` 顶部）。

路径缩写：UP=`C:\cx\async-upstream` 的 v0.22.10 `src/internal/event_loop/`；CORE=`%MOON_HOME%\lib\core\async\internal\event_loop\`；RTI=`...\runtime_internal\runtime_internal.mbt`；FORK=`async_rt\src\`。

## 总结论
A 的方向（host 复用上游 OS I/O）成立，B 现在不必做。但现稿的 A 不能直接定稿：缺三条载重事实，其中一条是实锤的版本错配。§4 能判别，但只覆盖一格，应改成"纯 C 先判前提，再用运行队列排序做端到端"。（→ 主会话据此让用户在 A/A2/缓做间选，用户定 **A2**。）

## 1. A vs B
- **host 循环实体在工具链 core 里、不在分叉。** 上游自 9466e659（v0.22.6 起）用 `%identity` 把调度器和循环强转成 core 的私有结构（UP `event_loop.mbt:62–76,88–92`、`../coroutine/scheduler.mbt:31–44`，`:40` 自称 "big temporary hack"）。取包、定时器、分派、`reschedule` 跑的是 CORE `event_loop.mbt:371–392` 和 `event_loop_windows.mbt:64–86`。方案稿"修复落在 io_windows.c"只对一半：解引用点在 core，分叉只能改提交/取消侧。耦合面还含 Coroutine 及状态枚举、IoHandle、Timer、Worker/Job，无编译期保护，错配即静默内存破坏。
- **实锤：v0.22.10 与本机工具链不配套。** UP `timer.mbt:24` 用 `@runtime_internal.timer_id`（0ae38cfb，11-18）；本机 core 0.10.20+65efd5b93（moonc 11-05）的 RTI `:15–72` 没有这个导出。接 v0.22.10 须先升工具链。退到 v0.22.8/9，分叉与 core 各有一个定时器编号计数器、共用一个集合（CORE `timer.mbt:47,53`），同进程两边都建定时器时会丢定时器。
- **工作区已在 host 上跑 rt 模式。** `netstack/netsock/netsock.mbt:58,74`、`s7plus/link/link_wbtest.mbt:69,158` 都用 `add_poller`/`IoWaiter`；`s7plus/moon.mod:17,20` 同时依赖两个 async。§2 的"native 下互斥"会让这些测试失去后端。这是 B 被低估的价值：只有轮询器与 OS I/O 在同一个循环里，mtcp 和真套接字才能同进程。
- **B 的风险没被低估。** 分叉没有 `async fn main`/`async test`（FORK `integration.mbt:19–22`），s7plus host_plc 有 39 个文件在用。A 是否也要付这笔入口改写未证实，应最先验。
- **建议补对比项 A2**：host 用分叉自有的自包含循环（分叉历史 11749de 里还在），迭代里加 `run_pollers`，只挑 v0.22.6–10 中与 core 共享无关的修复。无布局耦合、分派可改、host 上的 rt 模式自然解决；代价是与上游并入 core 的方向分叉。**（← 用户 11-24 选此。）**
- **仍选垫片版 A 的话，只钉版本不够**：①工具链与上游 tag 成对钉死，构建前校验 `moon version` 和 core/runtime 关键源文件哈希，不符就拒绝构建；②布局契约测试：两侧结构体/枚举声明逐字段比对，加 spawn/取消/定时器/worker/真实 I/O 的行为金丝雀；③升工具链前先过前两项。

## 2. §3 契约
- **"同一单调时基"不成立。** host `now()` 是墙钟（CORE `event_loop.mbt:203–208`，`...\runtime\env.c:800–802`）；rt 是单调钟（FORK `internal/event_loop/rt_port.c:71–74,144–149`）。应降为"只保证差值"，并写明 host 随改钟跳变。
- **"只结算一次/迟到完成"两端保证方式不同，现稿混成一条。** rt 是电平触发，明文允许伪唤醒（FORK `io_waiter.mbt:40–41`），天然满足。host 分派按（句柄，读/写方向）匹配，不按请求标识（CORE `event_loop_windows.mbt:77–84`，UP `io_windows.mbt:60`）。两条不变量都只靠前提 P："`GetOverlappedResult(FALSE)` 不报 INCOMPLETE，则完成包已出队"。P 不成立时不止"无害读"：迟到包会唤醒同句柄同方向的下一个请求。
- **漏掉的不变量**：①同片内"完成+取消"：host 吞掉取消并交付数据（UP `io_windows.mbt:54–70`），rt 抛取消。契约应写"要么生效并交付，要么无副作用"，共用测试不得断言是哪一种。②host 的 NeedWait 是屏蔽等待，超时交付没有上界。③关闭句柄前要收齐完成包；`fds` 以句柄值为键，值复用会错投。④"本轮新唤醒不在本轮运行"在两端是两份实现（UP `scheduler.mbt:63–78`，host 用 core 那份），要进共用测试。⑤rt 的通知锁存现已满足，应写成契约。

## 3. §2 分文件机制
- `targets` 分不出 host/固件，实际靠构建驱动暂存。但 moon.work 成员是原地编译，没有暂存步骤，**检入树只能是一种配置**，现稿没定是哪种。建议评估虚拟包（implement/overrides），由各主包、测试包选后端（p70 是否支持未证实）。
- `import` 是包级的：固件清单要连 `core/async`、`runtime_internal` 一起换，否则 core 的顶层初始化（RTI `:60–72`）会把 OS C 拉进固件。
- `#cfg(platform=…)` 取的是构建机（推断）：在 Windows 上给固件生成 C 时为真。固件暂存树应加检查：无 platform 门控，生成 C 里无 `moonbitlang_async_`/`moonbit_rt_` 符号。
- host `native-stub` 少列 5 个（UP `moon.pkg:26–37` 共 10 个）；三个固件构建器应共用一份覆盖清单。
- wasm/js 在两种配置下都没有循环实现。各仓 `preferred_target=native`，不是现役需求，但要显式声明不支持。

## 4. §4 用例
正结果是确证，但只测了"成功完成 × 命名管道"一格。五个盲点：
1. **判 P 用纯 C，不需要屏障。** 单线程里不调 `GetQueuedCompletionStatusEx` 就是停住取包者。用 `NtQueryIoCompletion` 的 Depth 作不耗包的独立信号，直接记录取包前后的 `OVERLAPPED.Internal`。
2. **漏了第二条 NoWait 分支**（UP `io_windows.c:345–347`）：出错完成，以及 `CancelIoEx` 当场生效。后者每次普通超时都走，不需要竞争，应排第一。
3. **管道不代表生产路径。** 矩阵应为 {TCP 回环收/发/AcceptEx/ConnectEx、UDP、管道、文件} × {成功、出错、被取消} × {同线程、他线程、他进程完成}，带 `FILE_SKIP_COMPLETION_PORT_ON_SUCCESS`（UP `iocp.c:33–37`），并记录 OS 版本。
4. **端到端窗口的造法。** 取消方第 R 轮取消，被取消协程 C 第 R+1 轮才跑，中间必取一次包（CORE `event_loop.mbt:381–389`），所以"先完成再取消"永远落在安全分支。应在第 R 轮先唤醒 D 再取消 C；D 先跑，同步完成对端写并确认 Depth=1，然后才轮到 C。
5. **"取包后到分派前"不可达**（同上 `:381–389`，中间不跑协程），静态论证即可。stub 注不进 core 的循环，这一支可删。
- 旁证：用 PageHeap 或 ASan 跑 host 全量，`IoResult` 走 `malloc/free`（UP `io_windows.c:124,301`），有 UAF 会直接崩。
- **更正一处**：v0.22.10 里 NeedWait 期间仍是 `Waiting`（UP `io_windows.mbt:61–69`），包到了必唤醒取消方。"return 1 挂死"更像是包已被取走，与"无 bug"一致；plan 的修法方向存疑。倾向 P 成立，但凭记忆、未证实。

## 5. 4 轨
- **加串行第 0 步**：定工具链与 tag 的配对、检入树默认配置、入口方式、host 上 rt 模式的去留。
- **Windows 判定改纯 C 后不依赖任何一轨**，应最先出结果。
- **固件选路与 host 恢复会同时改** 三份 `moon.pkg`、`event_loop.mbt`、`integration.mbt`、`async.mbt`。先落一个骨架提交，并写明 `coroutine`、`timer.mbt`、`now()` 归谁。
- **固件逐字节对照只对选路提交有效。** 共用代码同步本身就改映像（共用部分 16 文件 +72/−55），要分两个提交验收。

---

## 主会话抽查（2026-11-24，坐实两条载重事实）
- 版本错配：UP v0.22.10 `timer.mbt:24` `let timer_id : Ref[Int32] = @runtime_internal.timer_id`；本机 core `runtime_internal.mbt` grep `timer_id` 为空。**坐实**。
- core 耦合：UP `event_loop.mbt:63/66` `= "%identity"` 强转 `CoreEventLoop`，`:71` 注释 "the whole runtime sharing mechanism is a big temporary hack"。**坐实**。
