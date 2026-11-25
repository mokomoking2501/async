///|
extern "C" fn open_wakeup() -> Int32 = "afate_async_poll_open"

///|
extern "C" fn close_wakeup() -> Unit = "afate_async_poll_close"

///|
extern "C" fn wait_wakeup(delay : Int32) -> Int32 = "afate_async_poll_wait"

///|
/// 锁存一次唤醒，多个通知可以合并。
/// 宿主原生线程和固件任务可直接调用同一个 C 入口。
/// FreeRTOS 中断使用分叉端口的 ISR 入口。
pub extern "C" fn notify() -> Unit = "afate_async_poll_notify"

///|
/// 取绝对期限使用的单调毫秒数。原点由平台决定。
pub extern "C" fn now() -> Int64 = "afate_async_poll_now"
