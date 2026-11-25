///|
priv struct EventLoop {
  timers : @sorted_set.SortedSet[Timer]
  mut started : Bool
}

///|
let curr_loop : @ref.Ref[EventLoop?] = Ref(None)

///|
let external_loop : @ref.Ref[&@external_loop_integration.ExternalEventLoop?] = Ref(
  None,
)

///|
pub fn set_external_event_loop(
  loop_state : &@external_loop_integration.ExternalEventLoop,
) -> Unit {
  if curr_loop.val is Some(current) && current.started {
    abort("事件循环开始后不能登记外部循环")
  }
  guard external_loop.val is None else { abort("外部事件循环已登记") }
  external_loop.val = Some(loop_state)
}

///|
priv struct Hook {
  init : (() -> Unit raise)?
  exit : (() -> Unit raise)?
}

///|
let hooks : Array[Hook] = []

///|
pub fn register_hook(
  init? : () -> Unit raise,
  exit? : () -> Unit raise,
) -> Unit {
  hooks.push({ init, exit, })
}

///|
let deadlock_handler : @ref.Ref[(Array[SourceLoc]) -> Unit] = Ref(locs => {
  for loc in locs {
    eprintln("死锁中的任务创建于 \{loc}")
  }
  abort("异步事件循环死锁")
})

///|
pub fn set_deadlock_handler(f : (Array[SourceLoc]) -> Unit) -> Unit {
  deadlock_handler.val = f
}

///|
extern "C" fn port_attach() -> Int32 = "moonbit_corefork_rt_attach"

///|
extern "C" fn port_detach() = "moonbit_corefork_rt_detach"

///|
extern "C" fn wait(timeout : Int32) = "moonbit_corefork_rt_wait"

///|
pub extern "C" fn now() -> Int64 = "moonbit_corefork_rt_now_ms"

///|
extern "C" fn port_kind() -> Int32 = "moonbit_corefork_rt_port_kind"

///|
/// 当前运行的端口由 C 后端宏决定。
pub let platform : @types.Platform = match port_kind() {
  1 => MacOS
  2 => Windows
  3 => FreeRtos
  4 => BareMetal
  _ => Linux
}

///|
fn EventLoop::timeout(self : EventLoop) -> Int32? {
  if @coroutine.has_immediately_ready_task() {
    return Some(0)
  }
  self.timers.iter().head().map(timer => deadline_delay(timer.expire_time))
}

///|
fn deadline_delay(deadline : Int64) -> Int32 {
  let remaining = deadline - now()
  if remaining <= 0L {
    0
  } else if remaining > 0x7fffffffL {
    0x7fffffff
  } else {
    remaining.to_int()
  }
}

///|
fn EventLoop::drive(
  self : EventLoop,
  external : &@external_loop_integration.ExternalEventLoop?,
) -> Unit raise {
  let mut reported_deadlock = false
  while !@coroutine.all_coroutines().is_empty() {
    let timeout = self.timeout()
    if external is Some(loop_state) {
      loop_state.poll(timeout?)
    } else {
      if timeout is None && !reported_deadlock {
        reported_deadlock = true
        let locations = @coroutine.all_coroutines().iter().map(coro => coro.loc)
        (deadlock_handler.val)(locations.collect())
      }
      wait(timeout.unwrap_or(-1))
    }
    self.fire_timers()
    @coroutine.reschedule()
  }
}

///|
pub fn with_event_loop(main : async () -> Unit) -> Unit raise {
  guard curr_loop.val is None else { abort("不支持嵌套事件循环") }
  let loop_state = { timers: @sorted_set.SortedSet([]), started: false, }
  guard port_attach() != 0 else { abort("事件循环任务已登记") }
  curr_loop.val = Some(loop_state)
  defer {
    curr_loop.val = None
    port_detach()
  }
  defer {
    if external_loop.val is Some(external) {
      external_loop.val = None
      external.terminate()
    }
  }
  for hook in hooks {
    if hook.init is Some(init) {
      init()
    }
  }
  let task = @coroutine.spawn(main)
  // 初次调度让异步主函数在挂起前完成登记，随后固定循环模式。
  @coroutine.reschedule()
  loop_state.started = true
  loop_state.drive(external_loop.val)
  for hook in hooks {
    if hook.exit is Some(exit) {
      exit()
    }
  }
  ignore(task.unwrap())
}
