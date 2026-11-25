# async 统一方案：async_rt 直接成为唯一的 `async`

状态：方案稿（2026-11-23），**2026-11-24 定架构 A2**（见下）。分工（用户定）：本会话出方案、Codex 实现、host_plc 的取消语义迁移归 -08；关键的并发/取消与 host 后端代码由 Fable 审。

## 决策更新（2026-11-24）：分叉 core + 嵌入式后端（用户定，取代下面的 A2）

- **host**：直接用工具链自带的 `moonbitlang/core/async`，不再强转，也不自写 IOCP/epoll/kqueue 循环。
- **固件**：构建器设 `MOON_CORE_OVERRIDE` 指向由脚本生成的 core 分叉。分叉只把 `async/internal/event_loop` 换成 rt 循环，并去掉绑定操作系统的包。
- **`async_rt`**：收缩成后端补丁和生成脚本。
- **已实测**：覆盖变量生效、全局工具链不动、native 打包 3 秒、`async fn main` 在分叉上运行（此时后端仍是原版）。
- **离线原型（2026-11-24，`C:/cx/corefork`，未入库）**：rt 循环接进 core 后，HPM6E 裸机 RV32 ELF 能链接，没有未定义符号，也没有 OS 循环符号；`runtime_internal` 去掉了 stdio 初始化；`async fn main` 保留；分叉 native 测试 170/170。**还缺**：FreeRTOS 和 ISR 唤醒分支；根包导出 `add_poller`、`IoWaiter`、`notify`、`platform`；上板自测；host 上 mtcp 轮询器接 `ExternalEventLoop`；Windows 宿主链接时 moon 漏掉分叉的 `rt_port.c`。
- 下文 A2 的取消/释放规则仍作为 Windows 语义记录保留；host 循环不再由我们实现。
- **IOCP 取消竞态改挂到 core/async**（-08 指出，已核对）：工具链 `~/.moon/lib/runtime/io_windows.c:323` 的 `moonbit_rt_cancel_io_result` 与上游同构，`CancelIoEx` 后 `GetOverlappedResult(FALSE)` 返回成功就 `return 0`，注释同 v0.22.10；调用方是 `core/async/internal/event_loop/io_result.native.mbt:119`，`OVERLAPPED` 也在 `io_windows.c:125` 清零。所以下文 11-24 的 IOCP 实测结论可以直接套用：`hEvent=NULL` 时管道和 TCP 读没有复现 UAF，但安全性依赖一个未写进文档的行为；AcceptEx、ConnectEx、UDP、文件没测。“bug 是否存在”的判定还要做，对象改成 MoonBit 核心库，不再是 `moonbitlang/async`。在补齐这四类测试、并有一条能稳定走到该分支的直接用例之前，不改这段，也不向上游报。

## 决策（2026-11-24）：A2——分叉自有 host 循环（用户定，已被上一节取代）

Fable 复核（已抽查坐实）否定了"直接接上游 core 后端（下文方案 A）"：
- **host 循环实体在工具链 core、不在分叉**：上游自 v0.22.6 用 `%identity` 把调度器/循环强转进 core 私有结构（上游 `event_loop.mbt:63/66/71`，自称 "big temporary hack"），取包/分派/定时器都跑在 core。耦合无编译期保护，错配=静默内存破坏。
- **实锤版本错配**：v0.22.10 `timer.mbt:24` 用 `@runtime_internal.timer_id`，本机 core 未导出 → 接 0.22.10 须先升工具链。
- **host 已在跑 rt 模式**：netstack/netsock、s7plus/link 用 `add_poller`/`IoWaiter`，s7plus 同时依赖两个 async；方案 A 的 native 互斥会打断它们。
- **UAF 前提已实测（2026-11-24，`C:/cx/iocp-probe`，Windows 10.0.26300）**：前提 P（`GetOverlappedResult(FALSE)` 非 INCOMPLETE ⟹ 完成包已出队）**不是通用事实**。`hEvent` 为普通事件时，管道和 TCP 读各 10/10 轮出现“查询已返回 TRUE、完成包还在队列”的反例。上游 v0.20.2、v0.22.5、v0.22.10 的 `make_io_result` 都把 `OVERLAPPED` 清零，即 `hEvent=NULL`；这一支在约 300 ms 观测窗内 `Internal` 保持 `0x103`、查询返回 `ERROR_IO_INCOMPLETE`，走 NeedWait，未见反例。所以现有代码在管道和 TCP 读上没有复现 UAF，但它的安全性依赖这个未写进文档的行为；AcceptEx、ConnectEx、UDP、文件没测。**A2 不依赖它**：凡会投包的请求，`OVERLAPPED` 和缓冲都留到包出队并处理完才释放。

**选 A2**：分叉自己实现 host 事件循环（Windows IOCP / Unix epoll·kqueue）+ `run_pollers`，复用分叉自有的调度器/协程/timer，只摘上游与 core 共享无关的修复。无 core 耦合、支持 host rt 模式（mtcp + 真套接字同循环）、不升共享工具链。代价：与上游并入 core 的方向分道、循环自己维护。契合本项目"自己拥有整条栈"。

### A2 工作分解（取代下文"架构决策 A/B"与原步骤 2）
0. **串行第 0 步**：定检入树默认配置（moon.work 原地编译只能一种配置，Fable §2）、入口方式（分叉缺 `async fn main`/`async test`，s7plus host_plc 39 文件要用）、host rt 模式去留（保留）。
1. **纯 C UAF 前提探针**：管道和 TCP 读已测完（结论见上）。AcceptEx、ConnectEx、UDP、文件未测；A2 的释放规则不依赖这些结果，只有要给上游提 issue 时才需要补。
2. **分叉 host 循环**：IOCP/epoll/kqueue 作分叉自有后端，接分叉的 `event_loop.mbt`/`poller`/`io_waiter` + `run_pollers`；请求对象一律留到完成包出队并处理完才释放，关闭循环时取消后继续取包直到在途计数归零。
3. **host 仓迁移**：0.20.2 → 分叉（仍跨 0.22.0 breaking，面见 `async_delta_20261123.md` §C），按属主分片（-08 只 OPC UA，见步骤 4）。
4. **固件零回归**：rt_port 不动，三板映像对照。

§3 契约按 Fable 修正：时基只保证差值（host 墙钟、rt 单调）；"只结算一次/迟到完成"两端保证方式不同要分写；补"完成+取消同片""关闭句柄前收齐包""本轮新唤醒不本轮跑"等不变量。详见 `async_arch_review_fable_20261124.md`。

---
（以下 2026-11-23 的"架构决策 A/B"等章节保留作背景，已被上面的 A2 决策取代。）

## 目标

把 `async_rt`（模块名已是 `Afate2023/async`，v0.22.5-embedded.1）直接做成**整个工作区唯一的 async**：既服务裸机/嵌入式，也服务 host（Windows IOCP / Unix），同步到上游 0.22.x，并带上 host IOCP 取消 UAF 的修复。所有 host 仓从 `moonbitlang/async@0.20.2` 迁到 `Afate2023/async`。统一上线后撤掉 per-workspace 止血补丁。

目录 `async_rt` 可一并改名 `async`（模块名不用动，已是 `Afate2023/async`）。

## 现状与核心难点

- 上游 `moonbitlang/async`：最新 **0.22.10**（0.22.10 仍**未修**这个 IOCP 取消 UAF，见 `_build/async-upstream-20261123/issue.md`）。事件循环按目标选后端：`io_windows.c`（IOCP）、`io_unix`（epoll/kqueue）、wasm。
- host 仓（tlsstack/opcua/s7plus/ads/moonbit_rzn2l/engtools）钉 **0.20.2**。
- `async_rt`：事件循环**已重构成通用 `rt_port` 抽象**（`src/internal/event_loop/` 只有 `rt_port.c`+`poller.mbt`+`timer.mbt`，**没有 OS 后端文件**），为裸机移植设计；版本号 0.22.5-embedded.1（即已基于较新的上游基线）。

**核心难点**：统一不是"上游砍掉 host"那么简单——async_rt 换了一套事件循环架构。要让一个 `Afate2023/async` 同时服务裸机与 host，必须在两套模型间做调和。

## 架构决策（本方案建议，待评审）

**建议 A（多后端、按目标选）**：恢复上游的 host 事件循环（io_windows/io_unix）作为 host 目标的后端，保留 `rt_port` 作为裸机目标的后端，由 target/配置在编译期择一。上游本就有"按目标选后端"的骨架，async_rt 另加了 rt_port——统一 = 两者都在，择一。UAF 修复落在恢复进来的 `io_windows.c`。
- 优点：host 侧直接复用上游成熟 IOCP/epoll（含我们已验证的一行修复）；裸机侧不动 rt_port、零回归风险。
- 缺点：两套后端并存，模块变大；要确保公共 API 与取消语义在两套后端上一致。

**备选 B（rt_port 统一，host 做一个 rt_port 实现）**：host 也走 rt_port，用 IOCP/epoll 实现 port 接口。更优雅、长远单一模型；但工作量大、host 的 UAF 等价问题要在新 host-rt_port 里重新解决，风险高。

→ **默认走 A**（成熟、低回归），把 B 记为后续可选演进。此决策请 Fable 从接口契约角度复核后定。

## 工作分解

1. **上游对齐**（Codex）：把 async_rt 的基线对齐到上游 0.22.10（它已是 0.22.5-embedded，差距小），保留 rt_port 等嵌入式改动；产出"async_rt 相对 0.22.10 的增量清单"。增量清单**单列"测试夹具怎么迁"**：0.22.0 的"`catch` 不再捕获取消"对测试的冲击可能比产品代码还大（-08 实测 s7plus host_plc 测试里 with_timeout 151、catch 65、with_task_group 65，几乎每条用例靠 with_timeout 做超时），要给出夹具迁移范式。
2. **恢复 host 后端**（Codex 实现，Fable 审并发/取消）：按决策 A 把 io_windows/io_unix 事件循环接回，按目标与 rt_port 二选一。保证裸机目标仍只用 rt_port、EtherKit 等板固件零回归（固件镜像逐字节/符号对照）。
   - **IOCP 取消 UAF 的正确修复是本步的一个难子任务**（11-23 血的教训）：**不是**"一律 return 1"——那会挂死（取消方进 NeedWait 等排干唤醒，但事件循环排到该包时 io 已 Idle、不唤醒任何协程 → 永远等；-08 实测 host_plc 第一遍即挂）。原 `return 0` 是作者有意的 UAF-vs-挂死取舍（UB 读通常被 Idle 过滤、无害）。正确修复要**同时**避开 UAF 和挂死，多半得改"排干那个包之后唤醒取消方"的协调逻辑（取消方的 NeedWait 要能被真正唤醒），不是一行。配 Fable 定方案、并靠下面验收里那条"能稳定走到该分支的直接用例"证伪/证实。草稿 `_build/async-upstream-20261123/`（已 RETRACTED，勿提交）。
     - **先确认 bug 是否真存在**：v0.22.10 在该 `return 0` 旁加注释明说"OVERLAPPED 状态块只在完成包被消费时才更新，立即返回安全"——这否定了"必有一个排队包"的前提。观测到的挂死对"无 bug"与"有 bug"两种假设都成立（都会挂），**不能判别**。所以步骤 2 的第一步不是修，而是**判定**：查权威 Windows IOCP 语义（`OVERLAPPED.Internal` 在 I/O 完成时更新还是在完成包被 `GetQueuedCompletionStatus` 消费时更新）+ 跑那条直接用例。判定为"无 bug"就只保留注释、不动代码；判定为"有 bug"才做那个"排干后唤醒取消方"的多点修复。定论前不改这段、不提上游。
3. **host 仓迁移**（Codex 机械改 + 各属主确认）：tlsstack/opcua/s7plus/ads/moonbit_rzn2l/engtools 的 `import` 从 `moonbitlang/async` 改成 `Afate2023/async`，依赖从 0.20.2 升到统一版——**跨 0.22.0 breaking**（取消改编译器原语、`catch` 不再捕获取消、`add_defer` 要 nocancel、新增 `handle_cancellation`）。注意**不止各仓顶层**：如 s7plus 里引用 async 的包有 9 个（host_plc、host_client、tools 等），每个都要过取消语义，不是只改 import。
4. **各 host 应用的取消语义迁移**（按属主表分片，非一人包揽；host_plc 不是单一属主）：
   - **-08（装载线）：已定只接 OPC UA 这部分**（用户 11-23 定）——产品 `cmd/host_plc/opcua.mbt`、`opcua_load.mbt`；测试 `opcua_load_auth_wbtest.mbt`、`opcua_load_wbtest.mbt`、`opcua_wbtest.mbt`。范围（664e844）：产品 with_timeout 3 / catch 18 / add_defer 1 / 任务组·取消 6；测试 with_timeout 6 / catch 3 / 任务组 3。-08 这部分交 Codex 实现、新 Codex 会话审、再跑。
   - **其余 host_plc 不归 -08**：产品 `main`、`conn_host`、`nbsock`、`ob_comm`、`ouc`、`runtime_wait`、`webapi` 及只含 catch 的文件，加约 32 个测试文件——**按属主表逐文件找属主，"归 -d1 等"要落到具体会话**（-08 未核实这些属主；本会话在步骤 4 临近时用属主表/ledger 逐一落实）。
   - **开工条件与先后**：步骤 2、3 完成且步骤 1 已给出测试夹具迁移范式后开工；本会话把统一版提交号 + 范式发给各属主。host_plc native **全量**要等所有属主的片都迁完才有意义——各属主迁完各自片后，由本会话排定全量验收的先后与归属。
   - 全量范围参考（-08 测，664e844，产品非测试）：host_plc with_timeout 10 / catch 46 / add_defer 1 / 取消相关 14。
5. **root moon.work**（本会话，和 -71/-c0 的 lockwire 切换排窗口）：若目录改名 async_rt→async，更新成员；host 仓 import 迁移不改 moon.work（成员已在）。
6. **收尾**：撤掉 per-workspace 止血补丁（各会话移除 `C:/cx/asyncfix/async` 成员）；更新 netstack-plan 记忆与本仓 README。

## 验收

- 裸机：EtherKit/TLDR1/HPM6E 固件迁移前后镜像逐字节或符号对照无回归（交台架 Codex）。
- host：6 仓 native 测试全过；host_plc native 全量 + 写期限取消用例（-08）；UAF 不再复现。
- 取消语义：跨 0.22.0 的行为对照（with_timeout、defer/errdefer、handle_cancellation）。
- **UAF 的直接用例**（-08 提）：统一版要有一条能**稳定走到"已完成、完成包未消费"分支**的测试来证明修复，不能只靠 host_plc 写期限路径间接碰（13.16 记过"写超时无真实内核背压覆盖"，否则"UAF 不复现"只是没碰到）。这条用例本身要设计——造一个取消时机恰好落在完成包已投递、事件循环尚未排干的状态（可能需要可注入的调度点或 stub 完成端口）；作为步骤 2 的一个子任务，Fable 审其有效性。

## 风险

- 0.22.0 breaking 面大，host_plc 等取消密集代码要逐处迁，排期按 -08 节奏。
- async_rt 的嵌入式改动与上游 0.22.10 合并可能有冲突，先出增量清单再动。
- 两后端公共 API/取消语义一致性——Fable 审这条接口契约。

## 排期

**止血失败、已撤回**：原打算用 per-workspace 补丁（`C:/cx/asyncfix/async`，一律 return 1）止血，-08 实测它让 host_plc native 挂死，已撤回、各会话勿加该成员。所以**当前没有安全的快速止血**。但 UAF 是**既存且通常无害**的风险（UB 读被 Idle 状态过滤，一直如此、非本次新引入的回归），所以没有新的紧迫性，本统一工程仍**可从容做**——只是 IOCP 取消的正确修复成了步骤 2 里一个要配 Fable、要可复现用例的真任务，不再是"一行+已验证"。先做步骤 1（增量清单）与架构决策评审，再并行步骤 2/3，各 host 应用的取消迁移（步骤 4）按属主表、跟 -08 等排。
