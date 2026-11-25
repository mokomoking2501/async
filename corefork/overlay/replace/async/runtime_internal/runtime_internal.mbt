///|
#doc(hidden)
#internal(internal, "仅供工具链兼容使用")
#cfg(any(target="native", target="wasm"))
pub using @event_loop {with_event_loop, register_hook, set_deadlock_handler}
