# 旧 Afate2023/async 源码已删除

2026-11-29 起，嵌入式事件循环改由分叉 core（`../corefork/overlay`）提供，
轮询器、唤醒与单调时钟由 `../async_poll`（模块 `Afate2023/async_poll`）提供。
旧的 `moonbitlang/async` 0.22.5 嵌入式分叉不再维护，源码可从删除前的提交 174ebe3 取回。

本目录保留为空的源目录：不少工作区的 `moon.work` 仍把 `async_rt` 列为成员，
`moon.mod` 的 `source = "src"` 指向的目录不存在时，moon 会在发现包时报错。
