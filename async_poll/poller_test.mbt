///|
async test "注册与移除轮询器" {
  serial_case(() => {
    @async.with_timeout(2000, () => {
      let count = Ref(0)
      let poller = @async_poll.add_poller(() => {
        count.val += 1
        None
      })
      defer poller.remove()
      @async.pause()
      assert_true(count.val > 0)
      poller.remove()
      let removed_count = count.val
      @async_poll.notify()
      @async.pause()
      assert_eq(count.val, removed_count)
    })
  })
}

///|
async test "轮询期限驱动唤醒" {
  serial_case(() => {
    @async.with_timeout(2000, () => {
      let waiter = @async_poll.IoWaiter::new()
      let due = @async_poll.now() + 50L
      let fired = Ref(None)
      let poller = @async_poll.add_poller(() => {
        let current = @async_poll.now()
        if current < due {
          Some(due)
        } else {
          fired.val = Some(current)
          waiter.wake()
          None
        }
      })
      defer poller.remove()
      waiter.wait()
      guard fired.val is Some(when) else { fail("期限回调没有执行") }
      assert_true(when >= due)
    })
  })
}

///|
async test "None 后消费进入等待前发出的通知" {
  serial_case(() => {
    @async.with_timeout(2000, () => {
      let waiter = @async_poll.IoWaiter::new()
      let count = Ref(0)
      let poller = @async_poll.add_poller(() => {
        if waiter.has_waiters() {
          count.val += 1
          if count.val == 1 {
            @async_poll.notify()
          } else {
            waiter.wake()
          }
        }
        None
      })
      defer poller.remove()
      // 先让注册时的通知被消费，剩下的轮次由用例发出的通知驱动。
      @async.pause()
      waiter.wait()
      assert_eq(count.val, 2)
    })
  })
}

///|
async test "None 后由另一原生线程唤醒" {
  serial_case(() => {
    @async.with_timeout(2000, () => {
      let waiter = @async_poll.IoWaiter::new()
      let started = Ref(false)
      let thread_error = Ref(0)
      let poller = @async_poll.add_poller(() => {
        if waiter.has_waiters() {
          if !started.val {
            started.val = true
            thread_error.val = @test_support.start_notifier(50, () => {
              @async_poll.notify()
            })
            if thread_error.val != 0 {
              waiter.wake()
            }
          } else if @test_support.notifier_sent() {
            waiter.wake()
          }
        }
        None
      })
      defer poller.remove()
      defer (if started.val && thread_error.val == 0 {
        @test_support.join_notifier()
      })
      @async.pause()
      waiter.wait()
      assert_true(started.val)
      assert_eq(thread_error.val, 0)
      assert_true(@test_support.notifier_sent())
    })
  })
}

///|
async test "回调中的新轮询器下一轮生效" {
  serial_case(() => {
    @async.with_timeout(2000, () => {
      let waiter = @async_poll.IoWaiter::new()
      let child = Ref(None)
      let calls = Ref(0)
      let parent = @async_poll.add_poller(() => {
        if waiter.has_waiters() && child.val is None {
          child.val = Some(
            @async_poll.add_poller(() => {
              calls.val += 1
              waiter.wake()
              None
            }),
          )
        }
        None
      })
      defer parent.remove()
      defer (if child.val is Some(poller) { poller.remove() })
      @async.pause()
      waiter.wait()
      assert_eq(calls.val, 1)
    })
  })
}
