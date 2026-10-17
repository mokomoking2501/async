// Copyright 2026 Afate2023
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
/// An event source registered with `add_poller`.
pub struct Poller {
  priv inner : @event_loop.Poller
}

///|
/// Register an event source with the event loops of this task: `poll` runs
/// on every iteration after the ready tasks, handles what arrived, wakes the
/// tasks waiting for it (`IoWaiter`) and returns when it must run again
/// (`now()` milliseconds), or `None` when only a notification can give it
/// work. Other tasks and ISRs notify the loop from C with
/// `async_rt_notify()` / `async_rt_notify_from_isr()`.
pub fn add_poller(poll : () -> Int64?) -> Poller {
  { inner: @event_loop.add_poller(poll) }
}

///|
pub fn Poller::remove(self : Poller) -> Unit {
  self.inner.remove()
}

///|
/// Tasks waiting for one I/O condition (data on a socket, room to send, a
/// driver event), woken by a poller. Waiting counts as blocked on I/O, so
/// the dead lock check leaves it alone. Wake-ups may be spurious: a task
/// checks its condition again after `wait` returns.
pub struct IoWaiter {
  priv waiters : Array[@coroutine.Coroutine]
}

///|
pub fn IoWaiter::new() -> IoWaiter {
  { waiters: [] }
}

///|
/// Suspend until `wake`; cancellation raises.
pub async fn IoWaiter::wait(self : IoWaiter) -> Unit {
  let coro = @coroutine.current_coroutine()
  self.waiters.push(coro)
  defer {
    if self.waiters.search_by(c => physical_equal(c, coro)) is Some(index) {
      ignore(self.waiters.remove(index))
    }
  }
  @event_loop.suspend_io()
}

///|
/// Wake every task waiting now.
pub fn IoWaiter::wake(self : IoWaiter) -> Unit {
  for coro in self.waiters {
    coro.wake()
  }
}

///|
pub fn IoWaiter::has_waiters(self : IoWaiter) -> Bool {
  !self.waiters.is_empty()
}
