///|
/// 编译器为固件的异步入口调用此函数。
#coverage.skip
#doc(hidden)
pub fn run_async_main(main : async () -> Unit) -> Unit {
  @event_loop.with_event_loop(main) catch {
    err => {
      eprintln(err.to_string())
      exit(1)
    }
  }
}

///|
/// 安装单个外部事件循环。须在初始化或异步主函数首次挂起前调用。
pub using @event_loop {set_external_event_loop}

///|
extern "C" fn exit(code : Int32) = "exit"
