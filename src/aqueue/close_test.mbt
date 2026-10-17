// Copyright 2025 International Digital Economy Academy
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
test "put after closed" {
  @async.run(() => {
    let q = @async.Queue(kind=Unbounded)
    q.close()
    debug_inspect(
      @test_util.expect_error_async(() => q.put(42)),
      content="QueueAlreadyClosed",
    )
    debug_inspect(
      @test_util.expect_error_async(() => q.try_put(42)),
      content="QueueAlreadyClosed",
    )
  })
}

///|
test "get after closed" {
  @async.run(() => {
    let q = @async.Queue(kind=Unbounded)
    q.put(42)
    q.close()
    debug_inspect(q.get(), content="42")
    debug_inspect(
      @test_util.expect_error_async(() => q.get()),
      content="QueueAlreadyClosed",
    )
  })
}

///|
test "try_get after closed" {
  @async.run(() => {
    let q = @async.Queue(kind=Unbounded)
    q.put(42)
    q.close()
    debug_inspect(q.try_get(), content="Some(42)")
    debug_inspect(
      @test_util.expect_error_async(() => q.try_get()),
      content="QueueAlreadyClosed",
    )
  })
}

///|
test "get after hard close" {
  @async.run(() => {
    let q = @async.Queue(kind=Unbounded)
    q.put(42)
    q.close(clear=true)
    debug_inspect(
      @test_util.expect_error_async(() => q.get()),
      content="QueueAlreadyClosed",
    )
  })
}

///|
test "try_get after hard close" {
  @async.run(() => {
    let q = @async.Queue(kind=Unbounded)
    q.put(42)
    q.close(clear=true)
    debug_inspect(
      @test_util.expect_error_async(() => q.try_get()),
      content="QueueAlreadyClosed",
    )
  })
}

///|
test "close with blocking put" {
  @async.run(() => {
    let q = @async.Queue(kind=Blocking(1))
    q.put(1)
    @async.with_task_group() <| group => {
      let start = @async.now()
      group.spawn_bg() <| () => {
        @async.sleep(300)
        q.close()
      }
      debug_inspect(
        @test_util.expect_error_async(() => q.put(2)),
        content="QueueAlreadyClosed",
      )
      let now = @async.now()
      let duration = (now + 50 - start) / 300
      inspect(duration, content="1")
    }
  })
}

///|
test "close zero buffered with blocking put" {
  @async.run(() => {
    let q = @async.Queue(kind=Blocking(0))
    @async.with_task_group() <| group => {
      let start = @async.now()
      group.spawn_bg() <| () => {
        @async.sleep(300)
        q.close()
      }
      debug_inspect(
        @test_util.expect_error_async(() => q.put(2)),
        content="QueueAlreadyClosed",
      )
      let now = @async.now()
      let duration = (now + 50 - start) / 300
      inspect(duration, content="1")
    }
  })
}

///|
test "close with blocking get" {
  @async.run(() => {
    let q : @aqueue.Queue[Int32] = Queue(kind=Unbounded)
    @async.with_task_group() <| group => {
      let start = @async.now()
      group.spawn_bg() <| () => {
        @async.sleep(300)
        q.close()
      }
      debug_inspect(
        @test_util.expect_error_async(() => q.get()),
        content="QueueAlreadyClosed",
      )
      let now = @async.now()
      let duration = (now + 50 - start) / 300
      inspect(duration, content="1")
    }
  })
}

///|
test "close with completed get" {
  @async.run(() => {
    let q : @aqueue.Queue[Int32] = Queue(kind=Unbounded)
    @async.with_task_group() <| group => {
      group.spawn_bg() <| () => {
        debug_inspect(
          q.get(),
          content=(
            #|42
          ),
        )
      }
      // let the `get` fire first
      @async.pause()
      q.put(42)
      // here the value we just put is already delivered to `get`
      q.close()
      // one of `get` above and `try_get` here should suceed,
      // the value should not get swallowed.
      debug_inspect(
        @test_util.expect_error_async(() => q.try_get()),
        content=(
          #|QueueAlreadyClosed
        ),
      )
    }
  })
}
