// Copyright 2025 International Digital Economy Academy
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
/// Run `f` on a new event loop of the calling task until `f` and every task
/// it spawned have finished; raises the error of `f`.
///
/// moon provides `async fn main` and `async test` only for the package
/// `moonbitlang/async`, so programs and tests on this fork call `run`
/// instead: a FreeRTOS task body calls it once, a test wraps its body
/// (`test "..." { @async.run(() => { ... }) }`).
pub fn run(f : async () -> Unit) -> Unit raise {
  @event_loop.with_event_loop(() => with_task_group(_ => f()))
}

///|
/// An event source polled by the event loop (network stack, driver), see
/// `add_poller`.
pub using @event_loop {type Poller}

///|
/// Register an event source with the event loops of this task: `poll` runs
/// on every iteration after the ready tasks, handles what arrived, wakes the
/// tasks waiting for it and returns when it must run again (`now()`
/// milliseconds), or `None` when only a notification can give it work.
/// Other tasks and ISRs notify the loop from C with `async_rt_notify()` /
/// `async_rt_notify_from_isr()`.
pub using @event_loop {add_poller}

///|
/// Suspend the current task until it is woken (typically by a poller), as a
/// task blocked on I/O, which the dead lock check does not count.
pub using @event_loop {suspend_io}

///|
/// Make the next wait of the event loop return at once.
pub using @event_loop {notify}

///|
/// Tasks waiting for an I/O condition, woken by a poller (see `add_poller`).
pub using @event_loop {type IoWaiter}
