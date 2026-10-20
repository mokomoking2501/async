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
/// An event source the loop calls on every iteration: a network stack (its
/// frame rings and protocol timers) or a driver. `poll` handles what
/// arrived, wakes the coroutines waiting for it and returns when it must run
/// again (milliseconds, `now()` clock), or `None` when only an external
/// notification (`async_rt_notify`) can give it new work.
pub struct Poller {
  priv id : Int32
  priv poll : () -> Int64?
}

///|
let pollers : Array[Poller] = []

///|
let poller_id : Ref[Int32] = Ref(0)

///|
/// Register `poll` with every event loop of this task (it stays registered
/// across loops until removed).
pub fn add_poller(poll : () -> Int64?) -> Poller {
  poller_id.val += 1
  let poller = { id: poller_id.val, poll, }
  pollers.push(poller)
  poller
}

///|
pub fn Poller::remove(self : Poller) -> Unit {
  guard pollers.search_by(p => p.id == self.id) is Some(index) else { return }
  ignore(pollers.remove(index))
}

///|
/// Call every poller; the nearest deadline they returned.
fn run_pollers() -> Int64? {
  let mut deadline : Int64? = None
  // A poller may add or remove pollers: iterate over a snapshot.
  for poller in pollers.copy() {
    if (poller.poll)() is Some(t) {
      deadline = match deadline {
        Some(d) => Some(@cmp.minimum(d, t))
        None => Some(t)
      }
    }
  }
  deadline
}
