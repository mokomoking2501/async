///|
async test "取消清除 IoWaiter 登记且仍可复用" {
  serial_case(() => {
    @async.with_timeout(2000, () => {
      let waiter = @async_poll.IoWaiter::new()
      assert_false(waiter.has_waiters())
      @async.with_task_group(group => {
        let task = group.spawn(() => {
          @async.handle_cancellation(() => waiter.wait())
        })
        @async.pause()
        assert_true(waiter.has_waiters())
        task.cancel()
        assert_true(task.wait() is None)
      })
      assert_false(waiter.has_waiters())
      @async.with_task_group(group => {
        let first = group.spawn(() => waiter.wait())
        let second = group.spawn(() => waiter.wait())
        @async.pause()
        assert_true(waiter.has_waiters())
        waiter.wake()
        first.wait()
        second.wait()
      })
      assert_false(waiter.has_waiters())
    })
  })
}
