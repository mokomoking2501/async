///|
test "按截止时刻触发定时器并跳过已取消项" {
  let order = []
  with_event_loop(() => {
    ignore(Timer::new(30, () => order.push(30)))
    ignore(Timer::new(10, () => order.push(10)))
    Timer::new(0, () => order.push(0)).cancel()
    sleep(40)
  })
  assert_true(order == [10, 30])
}

///|
test "外部循环在调度后收到等待时间，退出时清理登记" {
  let trace = []
  let external = { trace, }
  with_event_loop(() => {
    set_external_event_loop(external)
    trace.push("任务启动")
    @coroutine.pause()
    sleep(20)
    trace.push("定时器完成")
  })
  assert_true(trace[0:2].to_owned() == ["任务启动", "立即轮询"])
  assert_true(trace.length() >= 5)
  assert_true(trace[trace.length() - 2] == "定时器完成")
  assert_true(trace[trace.length() - 1] == "清理")
  trace.clear()
  set_external_event_loop(external)
  with_event_loop(() => ())
  assert_true(trace == ["清理"])
}

///|
priv struct TestExternalLoop {
  trace : Array[String]
}

///|
impl @external_loop_integration.ExternalEventLoop for TestExternalLoop with fn poll(
  self,
  timeout?,
) {
  guard timeout is Some(delay) else { fail("预期有定时器或就绪协程") }
  self.trace.push(if delay == 0 { "立即轮询" } else { "定时轮询" })
  wait(delay)
}

///|
impl @external_loop_integration.ExternalEventLoop for TestExternalLoop with fn get_wakeup_callback_for_foreign_thread(
  _self,
) {
  () => ()
}

///|
impl @external_loop_integration.ExternalEventLoop for TestExternalLoop with fn terminate(
  self,
) {
  self.trace.push("清理")
}
