//// Drawing a program: call its draw function on the shape slider's value and
//// convert the list it returns into the Paths the animator renders.
////
//// The user's integers become the Float fields the geometry needs.

import errors.{type EvalError, BadDrawing, PathLimit}
import evaluator.{type GlobalFrame, type Value, VData, VInt, VList}
import gleam/int
import gleam/list
import gleam/result
import gleam/string
import limits
import shape.{
  type Path, type Point, type Shape, Arc, Circle, ColorLine, Kaleidoscope, Line,
  Path, Point, Polygon,
}

/// Call the program's draw function on shape_slider, returning its list of
/// paths or the evaluation error, so the app can show failures.
pub fn try_draw(
  shape_slider: Int,
  global: GlobalFrame,
) -> Result(List(Path), EvalError) {
  case evaluator.run("draw", [VInt(shape_slider)], global) {
    Ok(VList(items)) ->
      // The step allowance bounds what evaluation can build, but the
      // renderer redraws every path each frame, so a finished drawing is
      // also capped.
      case list.length(items) > limits.path_limit {
        True -> Error(PathLimit)
        False -> list.try_map(items, to_path)
      }
    Ok(_) -> Error(BadDrawing("return value of draw is not a list"))
    Error(err) -> Error(err)
  }
}

fn to_path(v: Value) -> Result(Path, EvalError) {
  case v {
    VData("Path", [shape, VInt(start), VInt(end), VInt(thickness)]) -> {
      use s <- result.try(to_shape(shape))
      Ok(Path(
        s,
        int.to_float(start),
        int.to_float(end),
        int.to_float(thickness),
      ))
    }
    _ -> Error(BadDrawing("some element is not a well-formed path"))
  }
}

fn to_shape(v: Value) -> Result(Shape, EvalError) {
  case v {
    VData("Line", [start, end]) -> {
      use a <- result.try(to_point(start))
      use b <- result.try(to_point(end))
      Ok(Line(a, b))
    }
    VData("ColorLine", [start, end, red, green, blue]) -> {
      use a <- result.try(to_point(start))
      use b <- result.try(to_point(end))
      use color <- result.try(to_color(red, green, blue))
      Ok(ColorLine(a, b, color))
    }
    VData("Circle", [center, radius, red, green, blue]) -> {
      use c <- result.try(to_point(center))
      use r <- result.try(to_int(radius, "a circle's radius"))
      use color <- result.try(to_color(red, green, blue))
      Ok(Circle(c, int.to_float(r), color))
    }
    VData(
      "Arc",
      [center, radius, from_angle, to_angle, red, green, blue],
    ) -> {
      use c <- result.try(to_point(center))
      use r <- result.try(to_int(radius, "an arc's radius"))
      use from <- result.try(to_int(from_angle, "an arc's start angle"))
      use to <- result.try(to_int(to_angle, "an arc's end angle"))
      use color <- result.try(to_color(red, green, blue))
      Ok(Arc(c, int.to_float(r), int.to_float(from), int.to_float(to), color))
    }
    VData("Polygon", [points, filled, red, green, blue]) -> {
      use pts <- result.try(to_points(points))
      use flag <- result.try(to_int(filled, "a polygon's filled flag"))
      use color <- result.try(to_color(red, green, blue))
      Ok(Polygon(pts, color, flag != 0))
    }
    VData("Kaleidoscope", [motif, copies]) -> {
      use shape <- result.try(to_shape(motif))
      use n <- result.try(to_int(copies, "a kaleidoscope's number of copies"))
      Ok(Kaleidoscope(shape, n))
    }
    _ -> Error(BadDrawing("a Path's shape must be a recognized shape"))
  }
}

fn to_points(v: Value) -> Result(List(Point), EvalError) {
  case v {
    VList(items) -> list.try_map(items, to_point)
    _ -> Error(BadDrawing("a polygon's points must be a list of points"))
  }
}

fn to_int(v: Value, what: String) -> Result(Int, EvalError) {
  case v {
    VInt(n) -> Ok(n)
    _ -> Error(BadDrawing("expected an integer for " <> what))
  }
}

fn to_color(red: Value, green: Value, blue: Value) -> Result(String, EvalError) {
  use r <- result.try(to_int(red, "a color channel"))
  use g <- result.try(to_int(green, "a color channel"))
  use b <- result.try(to_int(blue, "a color channel"))
  Ok("#" <> byte_hex(r) <> byte_hex(g) <> byte_hex(b))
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

fn to_point(v: Value) -> Result(Point, EvalError) {
  case v {
    VData("Point", [VInt(x), VInt(y)]) ->
      Ok(Point(int.to_float(x), int.to_float(y)))
    _ -> Error(BadDrawing("expected a Point"))
  }
}
