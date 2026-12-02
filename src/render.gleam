//// Convert each shape into a list of points called a RenderPath.

import gleam/float
import gleam/int
import gleam/list
import gleam/result
import gleam/string
import shape.{
  type Path, type Point, type Shape, Arc, Circle, ColorLine, Kaleidoscope, Line,
  Path, Point, Polygon,
}

/// One path as canvas.mjs setDrawing consumes it (field by field): the
/// polyline, stroke colour/width, and the start and end times (in tenths of a second)
/// between which the reveal runs — so the renderer's clock needs no shape
/// knowledge. `filled` also fills the revealed outline.
pub type RenderPath {
  RenderPath(
    points: List(Point),
    thickness: Float,
    color: String,
    start: Float,
    end: Float,
    filled: Bool,
  )
}

// ── The canvas (canvas.mjs) ───────────────────────────────────────────────────

/// Replace the drawing being animated in the page's
/// `<canvas id="animation-canvas">` element. If that element doesn't appear within
/// about 10 seconds, this logs an error to the browser console. This keeps the
/// current time, so a drawing that replaces a finished one appears complete. To
/// animate it from the start, also call reset_clock.
@external(javascript, "./canvas.mjs", "setDrawing")
pub fn set_drawing(paths: List(RenderPath)) -> Nil

/// Set the animation's speed, as a multiple of its normal speed: 1.0 is normal and
/// is where it starts, 0.0 pauses, and a negative rate plays it backward.
/// Time stops at the start of the drawing and when its last path finishes, so
/// playing a finished drawing again takes a call to reset_clock.
@external(javascript, "./canvas.mjs", "setSpeed")
pub fn set_speed(rate: Float) -> Nil

/// Jump the animation back to its start, where the canvas is empty.
@external(javascript, "./canvas.mjs", "resetClock")
pub fn reset_clock() -> Nil

// One outline before it is given the path's timing. A kaleidoscope turns one
// stroke into several of these.
type Stroke {
  Stroke(points: List(Point), color: String, filled: Bool)
}

/// The first outline of a path. A kaleidoscope has more than one; use
/// render_paths to keep all of them.
pub fn render_path(path: Path, color: String) -> RenderPath {
  case render_paths(path, color) {
    [first, ..] -> first
    [] ->
      RenderPath([], path.thickness, color, path.start, path.end, False)
  }
}

/// Every outline a path draws, including each reflected copy of a kaleidoscope.
pub fn render_paths(path: Path, color: String) -> List(RenderPath) {
  list.map(geometry(path.shape, color), fn(stroke) {
    RenderPath(
      stroke.points,
      path.thickness,
      stroke.color,
      path.start,
      path.end,
      stroke.filled,
    )
  })
}

/// A freehand stroke, mirrored `mirrors` times. Each sample is x, y, and
/// milliseconds since the pen went down. When `instant` is false, each segment
/// keeps the time the hand took, so the replay grows the way the stroke was drawn.
pub fn traced_paths(
  samples: List(#(Int, Int, Int)),
  mirrors: Int,
  instant: Bool,
) -> List(RenderPath) {
  list.flat_map(traced_segments(samples, mirrors, instant), fn(path) {
    render_paths(path, warm_hex(0.62))
  })
}

/// Red, green, blue, and thickness for one piece of a freehand stroke.
/// Speed is world units per millisecond. A slow piece is a little thicker and
/// lighter; a fast piece stays thin. The hue does not change from piece to piece.
pub fn gesture_ink(
  x1: Int,
  y1: Int,
  t1: Int,
  x2: Int,
  y2: Int,
  t2: Int,
) -> #(Int, Int, Int, Int) {
  let pace = pace_of(stroke_speed(x1, y1, t1, x2, y2, t2))
  let #(red, green, blue) = hsl_to_rgb(22.0, 0.48, 0.73 -. pace *. 0.13)
  let thickness = 5 - float.round(pace *. 3.0)
  #(red, green, blue, int.clamp(thickness, min: 2, max: 5))
}

fn traced_segments(
  samples: List(#(Int, Int, Int)),
  mirrors: Int,
  instant: Bool,
) -> List(Path) {
  case samples {
    [#(x1, y1, t1), #(x2, y2, t2), ..rest] -> {
      let start = case instant {
        True -> 0
        False -> t1 / 100
      }
      let end = case instant {
        True -> 0
        False -> {
          let finish = t2 / 100
          case finish > start {
            True -> finish
            False -> start + 1
          }
        }
      }
      let #(red, green, blue, thickness) =
        gesture_ink(x1, y1, t1, x2, y2, t2)
      let segment =
        Path(
          Kaleidoscope(
            ColorLine(
              Point(int.to_float(x1), int.to_float(y1)),
              Point(int.to_float(x2), int.to_float(y2)),
              warm_hex_rgb(red, green, blue),
            ),
            mirrors,
          ),
          int.to_float(start),
          int.to_float(end),
          int.to_float(thickness),
        )
      [segment, ..traced_segments([#(x2, y2, t2), ..rest], mirrors, instant)]
    }
    _ -> []
  }
}

// World units per millisecond between two samples.
fn stroke_speed(
  x1: Int,
  y1: Int,
  t1: Int,
  x2: Int,
  y2: Int,
  t2: Int,
) -> Float {
  let dx = int.to_float(x2 - x1)
  let dy = int.to_float(y2 - y1)
  let dist = case float.square_root(dx *. dx +. dy *. dy) {
    Ok(d) -> d
    Error(_) -> 0.0
  }
  let elapsed = case t2 - t1 < 1 {
    True -> 1
    False -> t2 - t1
  }
  dist /. int.to_float(elapsed)
}

// 0 when the pen is slow, 1 when it is fast. About 0.12 units per millisecond
// is a careful drag; about 1.6 is a quick flick.
fn pace_of(speed: Float) -> Float {
  float.clamp({ speed -. 0.12 } /. 1.48, min: 0.0, max: 1.0)
}

fn warm_hex(light: Float) -> String {
  let #(red, green, blue) = hsl_to_rgb(22.0, 0.48, light)
  warm_hex_rgb(red, green, blue)
}

fn warm_hex_rgb(red: Int, green: Int, blue: Int) -> String {
  "#" <> byte_hex(red) <> byte_hex(green) <> byte_hex(blue)
}

fn geometry(shape: Shape, default_color: String) -> List(Stroke) {
  case shape {
    Line(a, b) -> [Stroke([a, b], default_color, False)]
    ColorLine(a, b, color) -> [Stroke([a, b], color, False)]
    Circle(center, radius, color) -> [
      Stroke(arc_points(center, radius, 0.0, 360.0), color, False),
    ]
    Arc(center, radius, from_angle, to_angle, color) -> [
      Stroke(arc_points(center, radius, from_angle, to_angle), color, False),
    ]
    Polygon(points, color, filled) -> [Stroke(points, color, filled)]
    Kaleidoscope(motif, copies) ->
      reflect(geometry(motif, default_color), copies)
  }
}

// At most 24 copies, so a motif cannot multiply without bound. Copy 0 is the
// motif itself. Every other copy is mirrored across the y axis and then rotated,
// which alternates the wedges the way a kaleidoscope does.
fn reflect(strokes: List(Stroke), copies: Int) -> List(Stroke) {
  let copies = int.clamp(copies, min: 1, max: 24)
  reflect_from(strokes, copies, 0)
}

fn reflect_from(strokes: List(Stroke), copies: Int, i: Int) -> List(Stroke) {
  case i >= copies {
    True -> []
    False -> {
      let turn = int.to_float(i) *. 360.0 /. int.to_float(copies)
      let turned =
        list.map(strokes, fn(stroke) {
          let points = case i % 2 == 1 {
            True -> list.map(stroke.points, fn(p) { rotate(mirror_x(p), turn) })
            False -> list.map(stroke.points, fn(p) { rotate(p, turn) })
          }
          Stroke(..stroke, points: points, color: tint_copy(stroke.color, i, copies))
        })
      list.append(turned, reflect_from(strokes, copies, i + 1))
    }
  }
}

fn mirror_x(p: Point) -> Point {
  Point(0.0 -. p.x, p.y)
}

fn rotate(p: Point, degrees: Float) -> Point {
  let t = degrees *. pi /. 180.0
  let c = cos(t)
  let s = sin(t)
  Point(p.x *. c -. p.y *. s, p.x *. s +. p.y *. c)
}

// Each reflected copy is nudged a little further around the hue, so wedges
// can be told apart without jumping to a new colour family.
fn tint_copy(color: String, i: Int, copies: Int) -> String {
  case i {
    0 -> color
    _ ->
      case parse_hex(color) {
        Error(_) -> color
        Ok(#(r, g, b)) -> {
          let #(h, s, l) = rgb_to_hsl(r, g, b)
          let step = 360.0 /. int.to_float(int.max(copies, 1)) *. 0.16
          let #(r2, g2, b2) =
            hsl_to_rgb(wrap_degrees(h +. int.to_float(i) *. step), s, l)
          "#" <> byte_hex(r2) <> byte_hex(g2) <> byte_hex(b2)
        }
      }
  }
}

fn parse_hex(color: String) -> Result(#(Int, Int, Int), Nil) {
  case string.starts_with(color, "#") && string.length(color) == 7 {
    True -> {
      use r <- result.try(int.base_parse(string.slice(color, 1, 2), 16))
      use g <- result.try(int.base_parse(string.slice(color, 3, 2), 16))
      use b <- result.try(int.base_parse(string.slice(color, 5, 2), 16))
      Ok(#(r, g, b))
    }
    False -> Error(Nil)
  }
}

fn byte_hex(n: Int) -> String {
  let n = int.clamp(n, min: 0, max: 255)
  case int.to_base_string(n, 16) {
    Ok(text) -> {
      let text = string.lowercase(text)
      case string.length(text) {
        1 -> "0" <> text
        _ -> text
      }
    }
    Error(_) -> "00"
  }
}

fn wrap_degrees(h: Float) -> Float {
  let turns = float.truncate(h /. 360.0)
  let y = h -. int.to_float(turns) *. 360.0
  case y <. 0.0 {
    True -> y +. 360.0
    False -> y
  }
}

fn rgb_to_hsl(r: Int, g: Int, b: Int) -> #(Float, Float, Float) {
  let rf = int.to_float(r) /. 255.0
  let gf = int.to_float(g) /. 255.0
  let bf = int.to_float(b) /. 255.0
  let max = float.max(rf, float.max(gf, bf))
  let min = float.min(rf, float.min(gf, bf))
  let l = { max +. min } /. 2.0
  let d = max -. min
  case d <. 0.0001 {
    True -> #(0.0, 0.0, l)
    False -> {
      let s = case l >. 0.5 {
        True -> d /. { 2.0 -. max -. min }
        False -> d /. { max +. min }
      }
      let h = case rf >=. gf && rf >=. bf {
        True -> { gf -. bf } /. d
        False ->
          case gf >=. bf {
            True -> { bf -. rf } /. d +. 2.0
            False -> { rf -. gf } /. d +. 4.0
          }
      }
      #(wrap_degrees(h *. 60.0), s, l)
    }
  }
}

fn hsl_to_rgb(h: Float, s: Float, l: Float) -> #(Int, Int, Int) {
  case s <. 0.0001 {
    True -> {
      let c = channel(l)
      #(c, c, c)
    }
    False -> {
      let q = case l <. 0.5 {
        True -> l *. { 1.0 +. s }
        False -> l +. s -. l *. s
      }
      let p = 2.0 *. l -. q
      let hk = h /. 360.0
      #(
        channel(hue_channel(p, q, hk +. 1.0 /. 3.0)),
        channel(hue_channel(p, q, hk)),
        channel(hue_channel(p, q, hk -. 1.0 /. 3.0)),
      )
    }
  }
}

fn hue_channel(p: Float, q: Float, t: Float) -> Float {
  let t = case t <. 0.0 {
    True -> t +. 1.0
    False -> t
  }
  let t = case t >. 1.0 {
    True -> t -. 1.0
    False -> t
  }
  case t <. 1.0 /. 6.0 {
    True -> p +. { q -. p } *. 6.0 *. t
    False ->
      case t <. 0.5 {
        True -> q
        False ->
          case t <. 2.0 /. 3.0 {
            True -> p +. { q -. p } *. { 2.0 /. 3.0 -. t } *. 6.0
            False -> p
          }
      }
  }
}

fn channel(x: Float) -> Int {
  float.round(x *. 255.0)
  |> int.clamp(min: 0, max: 255)
}

// A circle or arc as a polyline. 0 degrees points right and the angle grows
// clockwise. The step count follows the sweep, and stays between 8 and 96.
fn arc_points(
  center: Point,
  radius: Float,
  from_angle: Float,
  to_angle: Float,
) -> List(Point) {
  let sweep = to_angle -. from_angle
  let steps =
    float.absolute_value(sweep) /. 6.0
    |> float.round
    |> int.clamp(min: 8, max: 96)
  sample_arc(center, radius, from_angle, sweep, steps, 0)
}

fn sample_arc(
  center: Point,
  radius: Float,
  from_angle: Float,
  sweep: Float,
  steps: Int,
  i: Int,
) -> List(Point) {
  case i > steps {
    True -> []
    False -> {
      let t = from_angle +. sweep *. int.to_float(i) /. int.to_float(steps)
      let rad = t *. pi /. 180.0
      [
        Point(
          center.x +. radius *. cos(rad),
          center.y +. radius *. sin(rad),
        ),
        ..sample_arc(center, radius, from_angle, sweep, steps, i + 1)
      ]
    }
  }
}

const pi = 3.141592653589793

const tau = 6.283185307179586

fn sin(x: Float) -> Float {
  let x = reduce(x)
  let x2 = x *. x
  let x3 = x2 *. x
  let x5 = x3 *. x2
  let x7 = x5 *. x2
  let x9 = x7 *. x2
  let x11 = x9 *. x2
  x -. x3 /. 6.0
  +. x5 /. 120.0
  -. x7 /. 5040.0
  +. x9 /. 362_880.0
  -. x11 /. 39_916_800.0
}

fn cos(x: Float) -> Float {
  let x = reduce(x)
  let x2 = x *. x
  let x4 = x2 *. x2
  let x6 = x4 *. x2
  let x8 = x6 *. x2
  let x10 = x8 *. x2
  1.0 -. x2 /. 2.0
  +. x4 /. 24.0
  -. x6 /. 720.0
  +. x8 /. 40_320.0
  -. x10 /. 3_628_800.0
}

// Bring an angle into [-pi, pi], where the Taylor series above is accurate.
fn reduce(x: Float) -> Float {
  let turns = float.truncate({ x +. pi } /. tau)
  let y = x -. int.to_float(turns) *. tau
  case y >. pi {
    True -> y -. tau
    False ->
      case y <. 0.0 -. pi {
        True -> y +. tau
        False -> y
      }
  }
}
