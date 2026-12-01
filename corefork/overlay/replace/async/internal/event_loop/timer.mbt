///|
struct Timer {
  id : UInt64
  expire_time : Int64
  callback : () -> Unit
}

///|
let sequence : @ref.Ref[UInt64] = Ref(0UL)

///|
pub fn Timer::new(duration : Int32, callback : () -> Unit) -> Timer {
  guard curr_loop.val is Some(loop_state) else {
    abort("未启动事件循环")
  }
  sequence.val += 1UL
  let timer = {
    id: sequence.val,
    expire_time: now() + duration.to_int64(),
    callback,
  }
  loop_state.timers.insert(timer)
  timer
}

///|
pub fn Timer::cancel(self : Timer) -> Unit {
  guard curr_loop.val is Some(loop_state) else {
    abort("未启动事件循环")
  }
  loop_state.timers.remove(self)
}

///|
impl Eq for Timer with fn equal(self, other) {
  self.id == other.id
}

///|
impl Compare for Timer with fn compare(self, other) {
  match self.expire_time.compare(other.expire_time) {
    0 => self.id.compare(other.id)
    order => order
  }
}

///|
fn EventLoop::fire_timers(self : EventLoop) -> Unit {
  let cutoff = now()
  // 先从集合中取出定时器，回调可安全地取消或添加定时器。
  while self.timers.iter().head() is Some(timer) && timer.expire_time <= cutoff {
    self.timers.remove(timer)
    (timer.callback)()
  }
}

///|
pub async fn sleep(duration : Int32) -> Unit noraise {
  let task = @coroutine.current_coroutine()
  let timer = Timer::new(duration, () => task.wake())
  defer timer.cancel()
  @coroutine.suspend()
}
