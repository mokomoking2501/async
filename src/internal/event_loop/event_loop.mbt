// Copyright 2025 International Digital Economy Academy
// Copyright 2026 Afate2023 (embedded event loop)
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

///|
/// The embedded event loop: one loop per FreeRTOS task (or host test),
/// single-threaded like the upstream one. Each iteration fires the expired
/// timers, runs the ready coroutines, calls the registered pollers (network
/// stacks, drivers) and then blocks in the port (`rt_port.c`) until the
/// nearest deadline, or until another task or an ISR calls `async_rt_notify`.
priv struct EventLoop {
  timers : @sorted_set.SortedSet[Timer]
  /// Coroutines suspended in `suspend_io`: they wait for a poller, so the
  /// loop is not dead locked while one exists.
  mut blocked_tasks : Int32
}

///|
let curr_loop : Ref[EventLoop?] = Ref(None)

///|
priv struct EventLoopHook {
  init : (() -> Unit raise)?
  exit : (() -> Unit raise)?
}

///|
let hooks : Array[EventLoopHook] = []

///|
/// Run `init` when an event loop starts and `exit` when it ends.
pub fn register_hook(
  init? : () -> Unit raise,
  exit? : () -> Unit raise,
) -> Unit {
  hooks.push({ init, exit, })
}

///|
extern "C" fn port_attach() = "moonbit_async_rt_attach"

///|
extern "C" fn port_detach() = "moonbit_async_rt_detach"

///|
extern "C" fn port_wait(timeout_ms : Int32) = "moonbit_async_rt_wait"

///|
extern "C" fn port_now_ms() -> Int64 = "moonbit_async_rt_now_ms"

///|
extern "C" fn port_kind() -> Int32 = "moonbit_async_rt_port_kind"

///|
extern "C" fn port_notify() = "async_rt_notify"

///|
/// Milliseconds of a monotonic clock (FreeRTOS: since boot). Timers use the
/// same clock.
pub fn now() -> Int64 {
  port_now_ms()
}

///|
/// The port the loop runs on.
pub let platform : @types.Platform = match port_kind() {
  0 => Linux
  1 => MacOS
  2 => Windows
  _ => FreeRtos
}

///|
/// Make the next wait of the loop return at once, as `async_rt_notify` does
/// for other tasks and ISRs.
pub fn notify() -> Unit {
  port_notify()
}

///|
/// Run `f` as the main task of a new event loop until every coroutine has
/// finished; raises the error of the main task.
pub fn with_event_loop(f : async () -> Unit) -> Unit raise {
  guard curr_loop.val is None else {
    abort("an event loop is already running on this task")
  }
  let evloop = { timers: @sorted_set.SortedSet([]), blocked_tasks: 0, }
  curr_loop.val = Some(evloop)
  port_attach()
  defer {
    port_detach()
    curr_loop.val = None
  }
  for hook in hooks {
    if hook.init is Some(init) {
      init()
    }
  }
  let main = @coroutine.spawn(() => f())
  @coroutine.reschedule()
  evloop.run_forever()
  ignore(main.unwrap())
}

///|
/// Suspend the current coroutine until it is woken (by a poller, a timer
/// callback or another coroutine), as a task blocked on I/O: the dead lock
/// check does not count it. Cancellation raises as in `@coroutine.suspend`.
pub async fn suspend_io() -> Unit {
  guard curr_loop.val is Some(evloop) else {
    abort("suspend_io outside an event loop")
  }
  evloop.blocked_tasks += 1
  defer {
    evloop.blocked_tasks -= 1
  }
  @coroutine.suspend()
}

///|
fn EventLoop::handle_timers(self : Self) -> Unit {
  let now = now()
  for timer in self.timers {
    if timer.expire_time <= now {
      (timer.callback)()
    } else {
      break
    }
  }
}

///|
/// Milliseconds the loop may block: 0 with a ready coroutine, otherwise up to
/// the nearest timer or poller deadline, -1 without any.
fn EventLoop::next_timeout(self : Self, poll_deadline : Int64?) -> Int32 {
  if @coroutine.has_immediately_ready_task() {
    return 0
  }
  let mut deadline = poll_deadline
  if self.timers.iter().head() is Some(first) {
    deadline = match deadline {
      Some(t) => Some(@cmp.minimum(t, first.expire_time))
      None => Some(first.expire_time)
    }
  }
  match deadline {
    None => -1
    Some(t) => {
      let timeout = t - now()
      if timeout <= 0 {
        0
      } else if timeout > 0x7fffffffL {
        0x7fffffff
      } else {
        timeout.to_int()
      }
    }
  }
}

///|
let deadlock_handler : Ref[(Array[SourceLoc]) -> Unit] = Ref(locs => {
  let locs = locs.map(loc => loc.to_string())
  println(
    "Dead lock detected. Tasks spawned at the following locations are still alive: \{Repr(locs)}",
  )
  panic()
})

///|
pub fn set_deadlock_handler(f : (Array[SourceLoc]) -> Unit) -> Unit {
  deadlock_handler.val = f
}

///|
fn check_dead_lock() -> Unit {
  let all_coros = @coroutine.all_coroutines().iter()
  let all_coros = all_coros.map(coro => coro.loc).collect()
  if all_coros.length() > 0 {
    (deadlock_handler.val)(all_coros)
  }
}

///|
fn EventLoop::run_forever(self : Self) -> Unit raise {
  let mut checked_deadlock = false
  for ;; {
    self.handle_timers()
    @coroutine.reschedule()
    // Pollers run after the coroutines, so they see what those queued
    // (data to send, sockets closed) before the loop blocks.
    let poll_deadline = run_pollers()
    if @coroutine.all_coroutines().is_empty() {
      break
    }
    let timeout = self.next_timeout(poll_deadline)
    if timeout < 0 && self.blocked_tasks == 0 && !checked_deadlock {
      // The user may decide to ignore the dead lock: check only once.
      checked_deadlock = true
      check_dead_lock()
    }
    port_wait(timeout)
  }
  for hook in hooks {
    if hook.exit is Some(exit) {
      exit()
    }
  }
}
