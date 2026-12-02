//// Mouse strokes on the animation canvas, reported as world-coordinate samples.

import lustre/effect.{type Effect}

@external(javascript, "./trace_ffi.mjs", "setTracing")
fn do_set_tracing(on: Bool, on_sample: fn(Int, Int, Int, Int) -> Nil) -> Nil

/// Listen for a stroke while `on` is true. Each sample is x, y, milliseconds
/// since the pen went down, and 1 on the sample that lifts the pen.
/// Turning listening off removes the previous listener.
pub fn set_tracing(
  on: Bool,
  on_sample: fn(Int, Int, Int, Int) -> msg,
) -> Effect(msg) {
  effect.from(fn(dispatch) {
    do_set_tracing(on, fn(x, y, ms, done) { dispatch(on_sample(x, y, ms, done)) })
  })
}
