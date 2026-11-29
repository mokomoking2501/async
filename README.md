# async_rt：MoonBit core async 的嵌入式分叉与轮询适配

宿主程序直接用工具链自带的 `moonbitlang/core/async`；固件用本仓库生成的分叉 core，
两边的应用代码相同，板上的轮询器、唤醒与单调时钟经 `Afate2023/async_poll` 接入。

| 目录 | 内容 |
| --- | --- |
| `corefork/overlay` | 分叉 core 的补丁正本与生成器：`generate.mbtx` 复制原版 core、覆盖 `async/internal/event_loop` 为 FreeRTOS 事件循环（`rt_port.c`）、删去 OS 包；接入步骤见 `BUILDER.md` |
| `async_poll` | 模块 `Afate2023/async_poll`：`add_poller`、`IoWaiter`、`notify`、`now`，宿主与分叉共用；契约见 `docs/contract.md`，迁移步骤见 `docs/migration.md` |
| `docs` | 统一方案、差异盘点、架构决定与审查记录（`async_unification_plan_20261123.md` 等） |
| `src` | 空：旧 `Afate2023/async`（moonbitlang/async 0.22.5 嵌入式分叉）的源码已于 2026-11-29 删除，见 `src/README.md` |

## 固件构建

- RZ/N2L：moonbit_rzn2l 的 `firmware_build` 按 `moon build --dry-run` 的链接图判断，用到 core/async 或 async_poll 的世界走分叉 core，
  `rt_port.c` 暂存进工程，通知下标 1（下标 0 是平台的以太网/ESC 通知）。
- TLDR1 APU1：moonbit_tldr1 的 `tools/amp.mbtx` 同样按链接图选择，`ASYNC_RT_NOTIFY_INDEX=0`。
- 中断经 C 入口 `async_rt_notify_from_isr` 唤醒事件循环。

## 写法

入口用 `@async.run_async_main`，循环内先 `@async_poll.install()`；资源的 start/stop 在同一次循环内配对；
读写用 `read_into` 与 `write(bytes[:])`，队列用 `@aqueue.Queue`，时间用 `@async_poll.now()`；
`allow-experimental-packages` 逐个列出用到的 `moonbitlang/core/async` 包；测试包在 `fn init { try! @async_poll.install() }` 里安装。
