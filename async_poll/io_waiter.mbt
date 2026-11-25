///|
/// 供协程等待某个 I/O 条件。唤醒后应重新检查条件。
struct IoWaiter {
  cond : @async.Cond
  mut pending : Int32
}

///|
/// 创建独立的 I/O 等待点。
pub fn IoWaiter::new() -> IoWaiter {
  { cond: @async.Cond(), pending: 0, }
}

///|
/// 挂起当前任务；在等待中取消会清除注册并传播取消。
pub async fn IoWaiter::wait(self : IoWaiter) -> Unit {
  self.pending += 1
  defer {
    self.pending -= 1
  }
  self.cond.wait()
}

///|
/// 唤醒当前所有等待者，并让外部轮询立即返回调度器。
pub fn IoWaiter::wake(self : IoWaiter) -> Unit {
  if self.has_waiters() {
    self.cond.broadcast()
    notify()
  }
}

///|
/// 是否有尚未从 wait 返回或随取消退出的任务。
pub fn IoWaiter::has_waiters(self : IoWaiter) -> Bool {
  self.pending > 0
}
