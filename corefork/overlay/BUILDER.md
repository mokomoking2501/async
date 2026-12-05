# 三块板的分叉 core 接入

在 Windows 上使用可写的本地工具链副本运行生成器。默认工作目录为
`C:/cx/corefork`，可用 `COREFORK_WORK` 指定。原版工具链默认来自
`%USERPROFILE%/.moon`，可用 `COREFORK_TOOLCHAIN` 指定。将 `MOON_HOME` 指向
工作目录下的 `toolhome`。以 `BelowNormal` 启动 Moon，并在生成前清除
`MOON_CORE_OVERRIDE`。

补丁的正本在 `async_rt/corefork/overlay`（本目录）。工作目录只放生成物
`gen/` 与工具链副本 `toolhome/`，不进仓库。用 `COREFORK_OVERLAY` 指向本目录；
不设时沿用 `<工作目录>/overlay`。

```text
COREFORK_OVERLAY=<async_rt>/corefork/overlay
moon run -j 2 --target wasm --frozen <async_rt>/corefork/overlay/generate.mbtx
```

生成器在 `gen/.corefork-stage` 完成复制、覆盖、打包和接口导出，再发布到
`gen/core`。在发布期间暂停使用同一生成目录的其他构建。若接管异常退出的
生成任务，先检查暂存目录里的 `previous` 是否是上一个可用版本。
生成器不需要探针工作树。离线验证时可将 `overlay/probe/main.mbt` 和
`overlay/probe/moon.pkg` 复制到隔离探针模块，再在独立 `moon.work` 中加入
`Afate2023/async_poll` 的本地模块。

## 剔除包的空占位（长期做法）

`remove.txt` 剔除的宿主子包（`async/process`、`async/socket`、`async/fs` 等）在
`gen/core` 里各留一个只含 `moon.pkg` 的空包。固件构建会解析整个 `moon.work`，
而工作区里的宿主包和工具（opcua、tlsstack、engtools、rzn2l tooling、swf_mel1 等）
都按约定导入 core/async 的这些子包；没有占位，解析阶段就报
`Cannot find import`，挡住所有固件。占位包不导出任何东西，固件代码若真的引用
其中的定义，仍会在编译期报错。

用户 2026-12-05 定：占位包作为工作区通用做法长期保留，宿主工具不为此挪出
固件模块。生成器负责写占位，`check_fork.mbtx` 校验占位目录只有 `moon.pkg`
且内容与生成器一致；每次重生 `gen/core` 后照常跑 `check_fork`。

## 构建和链接顺序

1. 在设定 `MOON_CORE_OVERRIDE` 之前，以宿主原版 core 运行下方的
   `check_fork.mbtx`。将本次实际执行的 `moon`、`moonc` 路径传入。检查失败即
   停止构建并重新生成。`corefork-version.json` 记录两个工具的版本输出，以及
   原版文件和 overlay 文件各自按相对路径排序的 Git blob 清单摘要。原版摘要
   排除了 `_build`、版本控制目录和受限文件。工具链检查使用戳内的版本值。
2. 对生成固件 C 的子进程设置 `MOON_CORE_OVERRIDE=<工作目录>/gen/core`。将
   `gen/core/async/internal/event_loop/rt_port.c` 显式加入板级 C 源清单并编译
   一次。Moon 的构建计划不包含此 C 文件。使用同一代工具链的 `moonbit.h`
   和下表中的目标宏。使用 `Afate2023/async_poll` 的固件也须以对应宏编译
   一次该包的 `wake.c`，以接入同一个端口。FreeRTOS 板还须沿用生成固件的
   内核、配置和端口头文件。
3. 将端口对象链接进固件，并在 GNU 链接命令中加
   `-Wl,--undefined=async_rt_notify_from_isr`。这个根符号让段回收保留旧入口，
   并在端口位于归档时拉入对象。端口对象应有唯一来源。
4. 在固件 ELF 生成后、剥除符号表或转换镜像前，以宿主原版 core 运行
   `check_elf.mbtx`。向检查子进程传入不含 `MOON_CORE_OVERRIDE` 的环境和该
   交叉工具链的 `nm`。只有两个指定符号都以全局代码强定义出现才允许继续。

```text
moon run -j 2 --target wasm --frozen <async_rt>/corefork/overlay/tools/check_fork.mbtx <分叉目录> <moon> <moonc>
moon run -j 2 --target wasm --frozen <async_rt>/corefork/overlay/tools/check_elf.mbtx <固件ELF> <目标nm>
```

| 构建器 | C 源接入点 | 端口与轮询的宏 |
|---|---|---|
| EtherKit `moonbit_rzn2l/src/tooling/firmware_build` | 加入 MoonBit 固件对象或归档的明确 C 输入，和 FSP 固件一起链接 | `RZN2L_FREERTOS_TARGET=1`、`ASYNC_RT_NOTIFY_INDEX=1` |
| TLDR1 `moonbit_tldr1/tools/amp.mbtx` | 加入 AMP C 桩暂存清单，沿用 Cortex-A35 的 FreeRTOS 端口 | `TLDR1_AMP=1`、`ASYNC_RT_FREERTOS=1`、`ASYNC_RT_NOTIFY_INDEX=0` |
| HPM6E `moonbit_hpm6e/src/tooling/hpm_build` | 加入裸机构建的 C 输入，与提供 `moonbit_hpm_monotonic_ns` 的时钟端口一同链接 | `COREFORK_HPM6E=1` |

FreeRTOS 循环任务必须独占指定通知槽，并在单核 FreeRTOS 实例中运行。重复登记
由 C 端临界区拒绝，MoonBit 收到失败后中止。驱动先存下事件，再从 C 调用
`async_rt_notify_from_isr`。调用中断的抢占优先级不得高于
`configMAX_SYSCALL_INTERRUPT_PRIORITY`，优先级数值按各端口的编码解释。
首轮轮询要检查积压事件，因为事件循环登记前的通知可能丢弃。单调时钟要求内核
提供 `vTaskSetTimeOutState` 及 `TimeOut_t`，毫秒值由一次快照计算。

`async_poll.install()` 在 `fn init` 或异步主函数首次挂起前调用。
事件循环每轮调度后调用已登记的外部 `poll`，把最近的 core 定时器转换成相对
等待上限。端口的单一等待点也接收 `async_poll.notify()` 和
`afate_async_poll_notify`。FreeRTOS 的这两个入口用于任务上下文。中断使用
`async_rt_notify_from_isr` 或 `moonbit_corefork_rt_notify_from_isr`。
`async_poll.now()` 和 core 定时器使用同一个单调毫秒时钟。

在 Windows native 上验证分叉时，额外令 C 编译器定义
`COREFORK_RT_PORT=1`，例如使用 `CL=/DCOREFORK_RT_PORT=1`，并让链接器
显式接收单独编译的 `rt_port.obj`，例如将对象绝对路径放入 MSVC 的
`LINK` 环境变量。在原版 core 上编译时清除该宏，让 `wake.c` 使用宿主唤醒实现。
