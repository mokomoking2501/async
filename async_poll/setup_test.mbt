///|
fn init {
  try! @async_poll.install()
}

///|
let test_gate : @async.Semaphore = @async.Semaphore(1)

///|
// 生成的驱动并发执行异步测试，串行用例以隔离通知和期限。
async fn serial_case(body : async () -> Unit) -> Unit {
  test_gate.acquire()
  defer test_gate.release()
  body()
}
