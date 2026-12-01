///|
fn init {
  try! @async_poll.install()
}

///|
let test_gate : @async.Semaphore = @async.Semaphore(1)

///|
async fn serial_case(body : async () -> Unit) -> Unit {
  test_gate.acquire()
  defer test_gate.release()
  body()
}

///|
async fn exchange_with_poller() -> Unit {
  let listener = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer listener.close()
  let addr = listener.local_addr()
  assert_true(addr.port > 0)
  let waiter = @async_poll.IoWaiter::new()
  let request_received = Ref(false)
  let state = Ref(0)
  let deadline = Ref(0L)
  let mock_finished = Ref(false)
  let poller = @async_poll.add_poller(() => {
    // 模拟协议栈：等待接收，推进一次定时状态，再唤醒等待响应的任务。
    if request_received.val && state.val == 0 {
      state.val = 1
      deadline.val = @async_poll.now() + 25L
    }
    if state.val == 1 {
      if @async_poll.now() < deadline.val {
        return Some(deadline.val)
      }
      state.val = 2
      waiter.wake()
    }
    None
  })
  defer poller.remove()
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      let conn = listener.accept()
      defer conn.close()
      assert_eq(conn.read_exactly(4), b"ping")
      request_received.val = true
      @async_poll.notify()
      while state.val != 2 {
        waiter.wait()
      }
      conn.write(b"pong!")
    })
    group.spawn_bg(() => {
      while state.val != 2 {
        waiter.wait()
      }
      mock_finished.val = true
    })
    let client = @socket.Tcp::connect(addr)
    defer client.close()
    client.write(b"ping")
    assert_eq(client.read_exactly(5), b"pong!")
  })
  assert_true(mock_finished.val)
  assert_eq(state.val, 2)
}

///|
async test "混合循环 TCP 回环和模拟协议栈" {
  serial_case(() => @async.with_timeout(3000, exchange_with_poller))
}

///|
async test "混合循环连续运行二十次" {
  serial_case(() => {
    for i in 1..<=20 {
      @async.with_timeout(3000, exchange_with_poller)
      println("混合回环 \{i}/20 完成")
    }
  })
}
