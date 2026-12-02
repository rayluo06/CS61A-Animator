//// Dotted mirror guides drawn on a second canvas while Draw is on.

import lustre/effect.{type Effect}

@external(javascript, "./guides_ffi.mjs", "showMirrors")
fn do_show(copies: Int) -> Nil

@external(javascript, "./guides_ffi.mjs", "hideMirrors")
fn do_hide() -> Nil

/// Show one dotted ray per mirror, or clear them when drawing is off.
pub fn sync(tracing: Bool, mirrors: Int) -> Effect(msg) {
  effect.from(fn(_) {
    case tracing {
      True -> do_show(mirrors)
      False -> do_hide()
    }
  })
}
