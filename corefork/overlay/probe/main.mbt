///|
async fn main {
  @async_poll.install()
  let clock_before = @async_poll.now()
  let runtime_now = @async.now()
  guard clock_before <= runtime_now && runtime_now <= @async_poll.now() else {
    abort("轮询与运行时的时钟不一致")
  }
  let queue : @aqueue.Queue[Int32] = @aqueue.Queue(kind=Blocking(1))
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      @async.sleep(10)
      queue.put(42)
    })
    guard queue.get() == 42 else { abort("异步队列返回异常") }
  })
  let waiter = @async_poll.IoWaiter::new()
  let deadline = @async_poll.now() + 10L
  let mut fired = false
  let poller = @async_poll.add_poller(() => {
    if @async_poll.now() < deadline {
      return Some(deadline)
    }
    if waiter.has_waiters() {
      fired = true
      waiter.wake()
    }
    None
  })
  defer poller.remove()
  waiter.wait()
  guard fired && !waiter.has_waiters() else { abort("I/O 等待未清理") }
  println("异步核心探针通过")
}
