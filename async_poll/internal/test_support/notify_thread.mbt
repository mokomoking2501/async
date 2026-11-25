///|
/// 启动一次性原生线程，在指定毫秒后调用与 core 相同的通知入口。
pub extern "C" fn start_notifier(
  delay : Int32,
  notify : FuncRef[() -> Unit],
) -> Int32 = "afate_async_poll_test_start"

///|
/// 线程是否已发布测试事件。
pub extern "C" fn notifier_sent() -> Bool = "afate_async_poll_test_sent"

///|
/// 汇合已启动的线程。
pub extern "C" fn join_notifier() -> Unit = "afate_async_poll_test_join"
