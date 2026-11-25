///|
/// 保留原版测试启动钩子。
#cfg(target="native")
pub extern "C" fn increase_current_thread_priority() -> Unit = "increase_current_thread_priority"

///|
/// 供非 native 目标保留同一测试入口。
#cfg(not(target="native"))
pub fn increase_current_thread_priority() -> Unit {

}
