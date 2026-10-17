# Afate2023/async：moonbitlang/async 的嵌入式分叉

上游 moonbitlang/async v0.22.5（分支 `embedded` 从标签 `v0.22.5` 分出，远端名 `upstream`）。用于 RZ/N2L 固件的 FreeRTOS
任务，也在主机上跑测试。

## 与上游的差别

1. **只保留与操作系统无关的部分**：`internal/coroutine`（调度器）、顶层 `@async`（任务组、计时器、超时、Mutex、Lazy、retry）、
   `aqueue`、`semaphore`、`cond_var`、`io` 及内部辅助包 `cancellable_queue`、`io_buffer`、`bytes_util`、`test_util`、`types`。
   fs、socket、process、pipe、stdio、signal、tls、http、websocket、gzip、shell、raw_fd、os_error、external_loop_integration、
   js_async 与它们的内部包、examples、test_programs 都已删除。
2. **模块名 `Afate2023/async`**：工作区的主机工具仍依赖官方 `moonbitlang/async`，同名会经 moon.work 顶替它们。包的最后一段仍是
   `async`，代码里的 `@async` 前缀不变。
3. **事件循环（`internal/event_loop`）重写**：每轮先触发到期计时器、运行就绪协程，再调用登记的轮询器（网络栈、驱动），然后在端口
   （`rt_port.c`）里等待最近的截止时间或外部通知。
   - FreeRTOS（定义 `RZN2L_FREERTOS_TARGET` 或 `ASYNC_RT_FREERTOS`）：等待任务通知下标 `ASYNC_RT_NOTIFY_INDEX`（默认 1；下标 0
     是 RZ/N2L 平台的以太网通知），要求 `configTASK_NOTIFICATION_ARRAY_ENTRIES >= 2`；时钟是扩展到 64 位的节拍数（毫秒）。
   - 主机：单线程；通知只让下一次等待立即返回；既无计时器、无轮询器截止时间、也无通知时等待会直接中止（没有东西能唤醒循环）。
   - 驱动与中断从 C 调 `async_rt_notify()` / `async_rt_notify_from_isr()`，它们只动 C 状态，不进 MoonBit。
4. **新增接口**（顶层）：`run(f)`、`add_poller(poll)` / `Poller::remove`、`suspend_io()`、`notify()`；`platform` 多了 `FreeRtos`。
5. **测试**：moon 只对名为 `moonbitlang/async` 的包提供 `async test` 与 `async fn main`。上游的 `async test` 由
   `tools/convert_async_tests.mbtx` 改写为 `test "…" { @async.run(() => { … }) }`；`all_any_test.mbt` 的失败信息快照里的行号随之变化。
   `io/README.mbt.md` 里读文件的例子（依赖 fs）已删。

## 用法

```moonbit nocheck
// FreeRTOS 任务体（同步函数）里：
@async.run(() => {
  @async.with_task_group(group => {
    group.spawn_bg(() => network_service())
    group.spawn_bg(() => opcua_server())
  })
})
```

事件源用 `add_poller`：`poll` 每轮在就绪任务之后运行，处理到达的数据、唤醒等待它的任务（任务用 `suspend_io` 挂起），返回下次必须
再调用它的时刻（`now()` 毫秒），或 `None`（只有通知才会带来新工作）。

## 合并上游

```bash
git fetch upstream --tags
git merge vX.Y.Z            # 冲突：被删的包保持删除；internal/event_loop 保留本分支
sed -i 's#moonbitlang/async#Afate2023/async#g' $(git ls-files | grep -E '(^|/)moon\.(pkg|mod)$')
moon run tools/convert_async_tests.mbtx -- $(grep -rl '^async test' --include=*.mbt --include=*.mbt.md src)
moon info
```

主机测试（Windows，经工作区的 MSVC 包装）：

```bash
moon run ../moonbit_rzn2l/tools/windows_toolchain_20260916.mbtx LOG moon -C async_rt test --target native
```

## 固件构建

固件构建（moonbit_rzn2l `firmware_build`）不读 moon.pkg 的 native-stub，用到本包时要把 `src/internal/event_loop/rt_port.c`
加进它的 C 源文件清单，并保证能包含 `FreeRTOS.h`、`task.h`。
