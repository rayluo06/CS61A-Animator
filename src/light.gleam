//// A laser and the mirrors its beam bounces off. The canvas overlay is drawn
//// from JavaScript; this module keeps the laser and applies each pointer event.

import gleam/float
import gleam/list
import lustre/effect.{type Effect}

pub type Tool {
  MoveLamp
  DrawMirror
  EraseMirror
}

pub type Mirror {
  Seg(x1: Float, y1: Float, x2: Float, y2: Float)
  Ring(cx: Float, cy: Float, r: Float)
  Box(x: Float, y: Float, w: Float, h: Float)
}

pub type Scene {
  Scene(
    on: Bool,
    tool: Tool,
    lamp_x: Float,
    lamp_y: Float,
    // Degrees clockwise from the right, the same way the drawings measure angles.
    aim: Float,
    mirrors: List(Mirror),
    drag: String,
    drag_i: Int,
    ox: Float,
    oy: Float,
    draft: List(#(Float, Float)),
    // The beam keeps traveling while this is set. Pause freezes the trace.
    playing: Bool,
    // Bumped by Replay so the trace starts again from the laser.
    play: Int,
    // 1 is slow and 10 is fast. 4 matches the original pace.
    beam: Int,
    // 0 leaves the whole trail. Higher values fade it out sooner.
    fade: Int,
    // One of the laser color names. The beam, its glow, and the device use it.
    color: String,
  )
}

pub fn initial() -> Scene {
  Scene(
    on: False,
    tool: MoveLamp,
    lamp_x: 160.0,
    lamp_y: -90.0,
    aim: 180.0,
    mirrors: [],
    drag: "none",
    drag_i: 0,
    ox: 0.0,
    oy: 0.0,
    draft: [],
    playing: True,
    play: 0,
    beam: 4,
    fade: 0,
    color: "red",
  )
}

/// Start the current trace over from the laser and let it run.
pub fn replay(scene: Scene) -> Scene {
  Scene(..scene, playing: True, play: scene.play + 1)
}

/// Freeze the trace where the beam is.
pub fn pause(scene: Scene) -> Scene {
  Scene(..scene, playing: False)
}

/// Continue a trace that was frozen.
pub fn resume(scene: Scene) -> Scene {
  Scene(..scene, playing: True)
}

pub fn tool_name(tool: Tool) -> String {
  case tool {
    MoveLamp -> "move"
    DrawMirror -> "draw"
    EraseMirror -> "erase"
  }
}

pub fn tool_from(name: String) -> Tool {
  case name {
    "draw" -> DrawMirror
    "erase" -> EraseMirror
    _ -> MoveLamp
  }
}

@external(javascript, "./light_ffi.mjs", "setLight")
fn do_set(
  active: Bool,
  tool: String,
  lamp_x: Float,
  lamp_y: Float,
  aim: Float,
  mirrors: List(Mirror),
  draft: List(#(Float, Float)),
  playing: Bool,
  play: Int,
  beam: Int,
  fade: Int,
  color: String,
  on_event: fn(String, String, Float, Float) -> Nil,
) -> Nil

/// Push the scene to the overlay. `on_event` receives the gesture name, the
/// part of the laser under the pointer, and the pointer in world coordinates.
pub fn sync(
  scene: Scene,
  on_event: fn(String, String, Float, Float) -> msg,
) -> Effect(msg) {
  effect.from(fn(dispatch) {
    do_set(
      scene.on,
      tool_name(scene.tool),
      scene.lamp_x,
      scene.lamp_y,
      scene.aim,
      scene.mirrors,
      scene.draft,
      scene.playing,
      scene.play,
      scene.beam,
      scene.fade,
      scene.color,
      fn(kind, shape, x, y) { dispatch(on_event(kind, shape, x, y)) },
    )
  })
}

pub fn on_event(
  scene: Scene,
  kind: String,
  shape: String,
  x: Float,
  y: Float,
) -> Scene {
  let x = float.clamp(x, min: -500.0, max: 500.0)
  let y = float.clamp(y, min: -500.0, max: 500.0)
  case kind {
    "down" -> down(scene, shape, x, y)
    "move" -> move(scene, x, y)
    "up" -> finish(scene, x, y)
    _ -> scene
  }
}

@external(javascript, "./light_ffi.mjs", "aimDegrees")
fn aim_degrees(dx: Float, dy: Float) -> Float

fn down(scene: Scene, target: String, x: Float, y: Float) -> Scene {
  case target {
    "aim" -> Scene(..scene, drag: "aim")
    "laser" ->
      Scene(
        ..scene,
        drag: "lamp",
        ox: x -. scene.lamp_x,
        oy: y -. scene.lamp_y,
      )
    _ ->
      case near_lamp(scene, x, y) {
        True ->
          Scene(
            ..scene,
            drag: "lamp",
            ox: x -. scene.lamp_x,
            oy: y -. scene.lamp_y,
          )
        False -> down_tool(scene, x, y)
      }
  }
}

fn down_tool(scene: Scene, x: Float, y: Float) -> Scene {
      case scene.tool {
        EraseMirror -> rub(Scene(..scene, drag: "erase"), x, y)
        DrawMirror -> Scene(..scene, drag: "draw", draft: [#(x, y)])
        MoveLamp ->
          case hit_index(scene.mirrors, x, y, 0) {
            Ok(i) ->
              case mirror_at(scene.mirrors, i) {
                Ok(mirror) -> {
                  let #(ax, ay) = anchor(mirror)
                  Scene(
                    ..scene,
                    drag: "mirror",
                    drag_i: i,
                    ox: x -. ax,
                    oy: y -. ay,
                  )
                }
                Error(_) -> scene
              }
            Error(_) -> scene
          }
      }
}

fn move(scene: Scene, x: Float, y: Float) -> Scene {
  case scene.drag {
    "lamp" ->
      Scene(..scene, lamp_x: x -. scene.ox, lamp_y: y -. scene.oy)
    "aim" ->
      Scene(..scene, aim: aim_degrees(x -. scene.lamp_x, y -. scene.lamp_y))
    "mirror" -> shift_mirror(scene, x, y)
    "draw" ->
      Scene(..scene, draft: extend_draft(scene.draft, x, y))
    "erase" -> rub(scene, x, y)
    _ -> scene
  }
}

fn finish(scene: Scene, x: Float, y: Float) -> Scene {
  case scene.drag {
    "draw" -> {
      let points = extend_draft(scene.draft, x, y)
      Scene(
        ..scene,
        drag: "none",
        draft: [],
        mirrors: list.append(scene.mirrors, commit_stroke(points)),
      )
    }
    _ -> Scene(..scene, drag: "none", draft: [])
  }
}

fn rub(scene: Scene, x: Float, y: Float) -> Scene {
  Scene(
    ..scene,
    mirrors: list.filter(scene.mirrors, fn(mirror) { !hits(mirror, x, y) }),
  )
}

fn shift_mirror(scene: Scene, x: Float, y: Float) -> Scene {
  case mirror_at(scene.mirrors, scene.drag_i) {
    Ok(mirror) -> {
      let #(ax, ay) = anchor(mirror)
      let moved =
        translate(mirror, x -. scene.ox -. ax, y -. scene.oy -. ay)
      Scene(..scene, mirrors: replace_at(scene.mirrors, scene.drag_i, moved))
    }
    Error(_) -> scene
  }
}

fn extend_draft(
  points: List(#(Float, Float)),
  x: Float,
  y: Float,
) -> List(#(Float, Float)) {
  case list.last(points) {
    Error(_) -> [#(x, y)]
    Ok(#(px, py)) -> {
      let dx = x -. px
      let dy = y -. py
      case dx *. dx +. dy *. dy <. 36.0 {
        True -> points
        False -> list.append(points, [#(x, y)])
      }
    }
  }
}

fn commit_stroke(points: List(#(Float, Float))) -> List(Mirror) {
  case points {
    [#(x1, y1), #(x2, y2), ..rest] -> [
      Seg(x1, y1, x2, y2),
      ..commit_stroke([#(x2, y2), ..rest])
    ]
    _ -> []
  }
}

fn near_lamp(scene: Scene, x: Float, y: Float) -> Bool {
  let dx = x -. scene.lamp_x
  let dy = y -. scene.lamp_y
  dx *. dx +. dy *. dy <=. 26.0 *. 26.0
}

fn anchor(mirror: Mirror) -> #(Float, Float) {
  case mirror {
    Seg(x1, y1, _, _) -> #(x1, y1)
    Ring(cx, cy, _) -> #(cx, cy)
    Box(x, y, _, _) -> #(x, y)
  }
}

fn translate(mirror: Mirror, dx: Float, dy: Float) -> Mirror {
  case mirror {
    Seg(x1, y1, x2, y2) -> Seg(x1 +. dx, y1 +. dy, x2 +. dx, y2 +. dy)
    Ring(cx, cy, r) -> Ring(cx +. dx, cy +. dy, r)
    Box(x, y, w, h) -> Box(x +. dx, y +. dy, w, h)
  }
}

fn hits(mirror: Mirror, x: Float, y: Float) -> Bool {
  case mirror {
    Seg(x1, y1, x2, y2) -> dist_to_seg(x, y, x1, y1, x2, y2) <=. 20.0
    Ring(cx, cy, r) -> {
      let d = dist(x, y, cx, cy)
      float.absolute_value(d -. r) <=. 20.0 || d <=. r
    }
    Box(bx, by, w, h) ->
      inside_box(bx, by, w, h, x, y)
      || dist_to_seg(x, y, bx, by, bx +. w, by) <=. 20.0
      || dist_to_seg(x, y, bx +. w, by, bx +. w, by +. h) <=. 20.0
      || dist_to_seg(x, y, bx +. w, by +. h, bx, by +. h) <=. 20.0
      || dist_to_seg(x, y, bx, by +. h, bx, by) <=. 20.0
  }
}

fn inside_box(
  x: Float,
  y: Float,
  w: Float,
  h: Float,
  px: Float,
  py: Float,
) -> Bool {
  let x2 = x +. w
  let y2 = y +. h
  px >=. float.min(x, x2)
  && px <=. float.max(x, x2)
  && py >=. float.min(y, y2)
  && py <=. float.max(y, y2)
}

fn hit_index(
  mirrors: List(Mirror),
  x: Float,
  y: Float,
  i: Int,
) -> Result(Int, Nil) {
  case mirrors {
    [] -> Error(Nil)
    [mirror, ..rest] ->
      case hits(mirror, x, y) {
        True -> Ok(i)
        False -> hit_index(rest, x, y, i + 1)
      }
  }
}

fn mirror_at(mirrors: List(Mirror), index: Int) -> Result(Mirror, Nil) {
  case mirrors {
    [] -> Error(Nil)
    [mirror, ..rest] ->
      case index {
        0 -> Ok(mirror)
        _ -> mirror_at(rest, index - 1)
      }
  }
}

fn replace_at(
  mirrors: List(Mirror),
  index: Int,
  mirror: Mirror,
) -> List(Mirror) {
  case mirrors {
    [] -> []
    [first, ..rest] ->
      case index {
        0 -> [mirror, ..rest]
        _ -> [first, ..replace_at(rest, index - 1, mirror)]
      }
  }
}

fn dist(x1: Float, y1: Float, x2: Float, y2: Float) -> Float {
  let dx = x2 -. x1
  let dy = y2 -. y1
  case float.square_root(dx *. dx +. dy *. dy) {
    Ok(d) -> d
    Error(_) -> 0.0
  }
}

fn dist_to_seg(
  px: Float,
  py: Float,
  x1: Float,
  y1: Float,
  x2: Float,
  y2: Float,
) -> Float {
  let vx = x2 -. x1
  let vy = y2 -. y1
  let len2 = vx *. vx +. vy *. vy
  let t = case len2 <. 0.0001 {
    True -> 0.0
    False ->
      float.clamp(
        { { px -. x1 } *. vx +. { py -. y1 } *. vy } /. len2,
        min: 0.0,
        max: 1.0,
      )
  }
  dist(px, py, x1 +. t *. vx, y1 +. t *. vy)
}
