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
test "host port reports the host platform" {
  assert_true(@async.platform is (Windows | Linux | MacOS))
}

///|
test "timers fire in deadline order" {
  let log = []
  @async.run(() => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        @async.sleep(30)
        log.push(30)
      })
      group.spawn_bg(() => {
        @async.sleep(10)
        log.push(10)
      })
      group.spawn_bg(() => {
        @async.sleep(20)
        log.push(20)
      })
    })
  })
  assert_eq(log, [10, 20, 30])
}

///|
/// A poller runs after the ready tasks of the same iteration: the flag a
/// task sets is seen before the loop blocks, so the waiter wakes without a
/// timer or a notification.
test "a poller sees what tasks did in the same iteration" {
  let ready = Ref(false)
  let waiter : Ref[@coroutine.Coroutine?] = Ref(None)
  let poller = @async.add_poller(() => {
    if ready.val && waiter.val is Some(coro) {
      waiter.val = None
      coro.wake()
    }
    None
  })
  defer poller.remove()
  let log = []
  @async.run(() => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        waiter.val = Some(@coroutine.current_coroutine())
        @async.suspend_io()
        log.push("woken")
      })
      group.spawn_bg(() => {
        log.push("set")
        ready.val = true
      })
    })
  })
  assert_eq(log, ["set", "woken"])
}

///|
/// A poller deadline keeps the loop polling (a network stack's
/// retransmission timer): no dead lock while a task waits in `suspend_io`.
test "a poller deadline drives the loop until the event" {
  let polls = Ref(0)
  let waiter : Ref[@coroutine.Coroutine?] = Ref(None)
  let start = @async.now()
  let poller = @async.add_poller(() => {
    polls.val += 1
    if @async.now() - start >= 20 && waiter.val is Some(coro) {
      waiter.val = None
      coro.wake()
      None
    } else {
      Some(@async.now() + 5)
    }
  })
  defer poller.remove()
  @async.run(() => {
    waiter.val = Some(@coroutine.current_coroutine())
    @async.suspend_io()
  })
  assert_true(@async.now() - start >= 20)
  assert_true(polls.val >= 2)
}

///|
/// `notify` makes the next wait return at once: a poller waiting for an
/// event from outside (here a task standing in for an ISR) gets polled.
test "notify wakes the loop for a poller" {
  let event = Ref(false)
  let waiter : Ref[@coroutine.Coroutine?] = Ref(None)
  let poller = @async.add_poller(() => {
    if event.val && waiter.val is Some(coro) {
      waiter.val = None
      coro.wake()
    }
    None
  })
  defer poller.remove()
  @async.run(() => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        waiter.val = Some(@coroutine.current_coroutine())
        @async.suspend_io()
      })
      group.spawn_bg(() => {
        @async.sleep(5)
        event.val = true
        @async.notify()
      })
    })
  })
  assert_true(waiter.val is None)
}

///|
test "run raises the error of its task" {
  try @async.run(() => fail("boom")) catch {
    Failure(message) => assert_true(message.contains("boom"))
    error => fail("unexpected error: \{error}")
  } noraise {
    _ => fail("run did not raise")
  }
}

///|
test "cancelling a task in suspend_io" {
  let log = []
  @async.run(() => {
    let result = @async.with_timeout_opt(10, () => {
      @async.suspend_io()
      log.push("not cancelled")
    })
    log.push(if result is None { "timed out" } else { "finished" })
  })
  assert_eq(log, ["timed out"])
}

///|
test "IoWaiter wakes every waiting task; waiting is not a dead lock" {
  let waiter = @async.IoWaiter::new()
  let ready = Ref(false)
  let poller = @async.add_poller(() => {
    if ready.val {
      waiter.wake()
    }
    Some(@async.now() + 1)
  })
  defer poller.remove()
  let log = []
  @async.run(() => {
    @async.with_task_group(group => {
      for i in 0..<3 {
        group.spawn_bg(() => {
          while !ready.val {
            waiter.wait()
          }
          log.push(i)
        })
      }
      group.spawn_bg(() => {
        @async.sleep(5)
        assert_true(waiter.has_waiters())
        ready.val = true
      })
    })
  })
  log.sort()
  assert_eq(log, [0, 1, 2])
  assert_false(waiter.has_waiters())
}
