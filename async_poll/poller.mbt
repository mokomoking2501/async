///|
/// 当前事件循环中的轮询器注册句柄。
struct Poller {
  mut callback : (() -> Int64?)?
}

///|
priv struct PollLoop {
  pollers : Array[Poller]
}

///|
let active_loop : Ref[PollLoop?] = Ref(None)

///|
/// 安装本包的外部循环。可在初始化时，或进入异步主函数后的
/// 首次挂起前调用。异步测试应在测试包的 fn init 中安装。
/// 同一循环重复安装无副作用。
pub fn install() -> Unit raise {
  if active_loop.val is None {
    let error = open_wakeup()
    if error != 0 {
      raise Failure::Failure(
        "创建轮询唤醒点失败（系统错误 \{error}）",
      )
    }
    let loop_state = { pollers: [], }
    @async.set_external_event_loop(loop_state)
    active_loop.val = Some(loop_state)
  }
}

///|
/// 在已经安装的循环里注册回调。每轮调用一次；返回单调毫秒期限，
/// 或用 None 表示此次无需安排定时唤醒。回调内新增的轮询器在下一轮生效。
pub fn add_poller(poll : () -> Int64?) -> Poller {
  guard active_loop.val is Some(loop_state) else {
    abort("注册轮询器前须安装 async_poll")
  }
  let poller = { callback: Some(poll), }
  loop_state.pollers.push(poller)
  notify()
  poller
}

///|
/// 移除注册。重复移除安全；尚未执行的回调从当前轮起跳过。
pub fn Poller::remove(self : Poller) -> Unit {
  guard self.callback is Some(_) else { return }
  self.callback = None
  if active_loop.val is Some(loop_state) &&
    loop_state.pollers.search_by(poller => physical_equal(poller, self))
    is Some(index) {
    ignore(loop_state.pollers.remove(index))
  }
}

///|
impl @external_loop_integration.ExternalEventLoop for PollLoop with fn poll(
  self,
  timeout?,
) {
  let core_deadline = timeout.map(delay => now() + delay.to_int64())
  let mut deadline = core_deadline
  // 回调可以改变注册表。快照固定本轮遍历边界，句柄保留当前删除状态。
  for poller in self.pollers.copy() {
    if poller.callback is Some(callback) &&
      callback() is Some(next) &&
      poller.callback is Some(_) {
      deadline = Some(
        deadline.map(current => @cmp.minimum(current, next)).unwrap_or(next),
      )
    }
  }
  let delay = match deadline {
    None => -1
    Some(t) => {
      let current = now()
      if t <= current {
        0
      } else {
        @cmp.minimum(t - current, 2147483647L).to_int()
      }
    }
  }
  let error = wait_wakeup(delay)
  if error != 0 {
    raise Failure::Failure(
      "等待轮询唤醒失败（系统错误 \{error}）",
    )
  }
}

///|
impl @external_loop_integration.ExternalEventLoop for PollLoop with fn get_wakeup_callback_for_foreign_thread(
  _self,
) {
  () => notify()
}

///|
impl @external_loop_integration.ExternalEventLoop for PollLoop with fn terminate(
  self,
) {
  for poller in self.pollers {
    poller.callback = None
  }
  self.pollers.clear()
  active_loop.val = None
  close_wakeup()
}
