///|
/// 单线程调度器在一轮协程执行后调用外部循环。
/// `poll` 接收最长相对等待时间，单位毫秒。零表示仅检查就绪事件，
/// 缺省表示可等待到被唤醒。这个方法同时负责检查外部事件和等待。
/// `terminate` 在事件循环结束时清理登记和外部资源。
///
/// 跨线程唤醒回调须锁存通知，且只能直接调用不操作 MoonBit 引用计数的
/// C 函数。分叉不创建后台等待线程。固件的外部循环应使用板级端口的
/// 等待点，以便接收驱动通过 C 入口发出的通知。
pub(open) trait ExternalEventLoop {
  fn poll(Self, timeout? : Int32) -> Unit raise
  fn get_wakeup_callback_for_foreign_thread(Self) -> FuncRef[() -> Unit]
  fn terminate(Self) -> Unit raise
}
