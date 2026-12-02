//// The drawing Path types produced by the evaluator and rendered by the
//// animator.
////
//// The canvas maps a 1000-wide box centred on the origin onto its full size, and
//// x, y, and thickness are all in those units.

/// A point in world coordinates.
pub type Point {
  Point(x: Float, y: Float)
}

pub type Shape {
  Line(start: Point, end: Point)
  // A line drawn in its own color. red, green, and blue have already been
  // turned into a "#rrggbb" string by the time the shape reaches the renderer.
  ColorLine(start: Point, end: Point, color: String)
  Circle(center: Point, radius: Float, color: String)
  // from_angle and to_angle are degrees. 0 points right, and the angle grows
  // clockwise, matching a canvas whose y axis points downward.
  Arc(
    center: Point,
    radius: Float,
    from_angle: Float,
    to_angle: Float,
    color: String,
  )
  Polygon(points: List(Point), color: String, filled: Bool)
  // copies of motif, rotated around the origin, with every other copy mirrored.
  Kaleidoscope(motif: Shape, copies: Int)
}

pub type Path {
  // start and end are the times (in tenths of a second) between which the path is
  // drawn: the reveal runs linearly from nothing at start to the complete shape at
  // end. A path with end <= start appears complete the moment it starts.
  Path(shape: Shape, start: Float, end: Float, thickness: Float)
}
