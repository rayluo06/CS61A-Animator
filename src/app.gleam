//// Animator -- an application for program-generated drawings.

import builtins
import data.{type Drawing, Drawing}
import drawing
import editor
import errors
import gleam/float
import gleam/int
import gleam/list
import gleam/result
import gleam/string
import guides
import light
import lustre
import lustre/attribute as attr
import lustre/effect.{type Effect}
import lustre/element.{type Element}
import lustre/element/html
import lustre/event
import parser
import render
import shape.{type Path}
import trace

/// Your app's public address, once you've deployed it in Problem 13, such as
/// "https://your-username.github.io/animator/".
pub const public_url = "https://rayluo06.github.io/CS61A-Animator/"

/// Set to True if you would like your app's URL included in the course gallery.
pub const include_app_in_gallery = True

/// A link to your video from Problem 14, which anyone with the link can watch.
pub const video_url =
  "https://drive.google.com/file/d/1J6ODmf23nNHJSxVQ66VQzJrWPyDbsNzb/view?usp=sharing"

/// Set to True if you would like your video included in the course gallery.
pub const include_video_in_gallery = True

const default_code =
  "fn draw(shape_slider: Int) -> List(Path) {\n  [Path(Line(Point(0, 0), Point(100, 100)), 0, 10, 2)]\n}\n"

const blank_code = "fn draw(shape_slider: Int) -> List(Path) {\n  []\n}\n"

// One stroke colour for every path. Path has no colour field of its own.
const stroke_color = "#f4e1b5"

// Shape slider domain, matching the built-in reference in the code panel.
const shape_min = 0

const shape_max = 100

// Speed is a multiple of normal speed. 1.0 plays forward, 0 pauses, and a
// negative rate rewinds. The canvas itself stops at the last path.
const speed_min = -2.0

const speed_max = 3.0

// How many reflected copies a freehand stroke becomes.
const mirror_min = 2

const mirror_max = 16

// ── Model ──────────────────────────────────────────────────────────────────────

pub type Model {
  Model(
    // Every named drawing, including the one open in the editor.
    drawings: List(Drawing),
    // Name of the drawing open in the editor.
    current: String,
    // The code in the editor.
    source: String,
    // Whether the code editor is shown.
    code_open: Bool,
    // The Int passed to draw. Range is [shape_min, shape_max].
    shape_slider: Int,
    // Playback rate passed to render.set_speed.
    speed: Float,
    // Empty when the latest evaluation succeeded. Otherwise the message to show.
    error: String,
    // A short confirmation, such as "Saved", separate from evaluation errors.
    notice: String,
    // Reflected copies of a stroke drawn on the canvas.
    mirrors: Int,
    // Whether the canvas is taking a stroke.
    tracing: Bool,
    // True between pen down and pen up.
    inking: Bool,
    // The stroke being drawn or last drawn: x, y, and milliseconds.
    ink: List(#(Int, Int, Int)),
    // Example names the user deleted, so loading does not put them back.
    removed: List(String),
    // The lamp, the mirrors it reflects from, and whether that section is open.
    lamp: light.Scene,
  )
}

pub type Msg {
  SetCode(String)
  SetShape(String)
  SetSpeed(String)
  OpenDrawing(String)
  NewDrawing
  CreateDrawing(String)
  Save
  ClearDrawing
  RenameDrawing
  ApplyRename(String)
  DeleteDrawing
  RemoveDrawing
  Replay
  ToggleCode
  ToggleTrace
  SetMirrors(String)
  Ink(Int, Int, Int, Int)
  ToggleLight
  SetLightTool(String)
  LightEvent(String, String, Float, Float)
  LaserReplay
  LaserPause
  SetBeamSpeed(String)
  SetBeamFade(String)
  SetBeamAim(String)
  SetBeamColor(String)
}

// ── Drawings library ───────────────────────────────────────────────────────────

fn source_named(drawings: List(Drawing), name: String) -> String {
  case list.find(drawings, fn(drawing) { drawing.name == name }) {
    Ok(drawing) -> drawing.source
    Error(_) -> default_code
  }
}

fn remember_source(model: Model, source: String) -> Model {
  let drawings =
    list.map(model.drawings, fn(drawing) {
      case drawing.name == model.current {
        True -> Drawing(..drawing, source: source)
        False -> drawing
      }
    })
  Model(..model, source: source, drawings: drawings)
}

fn save_library(model: Model) -> Effect(Msg) {
  effect.from(fn(_) {
    data.save_library(model.current, model.drawings, model.removed)
  })
}

// ── Evaluation and the canvas ──────────────────────────────────────────────────

// Parse and evaluate a draw function at the given shape-slider value, returning
// the rendered paths on success, or a human-readable message on failure.
fn run_source(shape_slider: Int, source: String) -> Result(List(Path), String) {
  case parser.parse_program(source, builtins.global_frame()) {
    Error(msg) -> Error(msg)
    Ok(program) ->
      drawing.try_draw(shape_slider, program)
      // Convert Error(EvalError) to Error(String) with a useful error message.
      |> result.map_error(errors.error_message)
  }
}

// The error text (empty on success) and the effect that pushes paths to the
// canvas. A drawing that does not parse or evaluate draws nothing.
fn evaluate(shape_slider: Int, source: String) -> #(String, Effect(Msg)) {
  case run_source(shape_slider, source) {
    Ok(paths) -> #("", show_paths(paths))
    Error(msg) -> #(msg, show_paths([]))
  }
}

fn show_paths(paths: List(Path)) -> Effect(Msg) {
  let rendered =
    list.flat_map(paths, fn(path) { render.render_paths(path, stroke_color) })
  effect.from(fn(_) { render.set_drawing(rendered) })
}

// Editing and the shape slider keep the clock where it is, so a finished
// drawing stays finished while you tweak it. Opening a drawing, creating one,
// and Replay jump back to the start. Playback then runs at the current speed
// and the canvas holds still once the last path has finished.
fn restart_clock() -> Effect(Msg) {
  effect.from(fn(_) { render.reset_clock() })
}

fn show_ink(
  ink: List(#(Int, Int, Int)),
  mirrors: Int,
  instant: Bool,
) -> Effect(Msg) {
  let rendered = render.traced_paths(ink, mirrors, instant)
  effect.from(fn(_) { render.set_drawing(rendered) })
}

// Turn the stroke into draw code, play its growth from the start, and keep it.
fn play_ink(
  model: Model,
  ink: List(#(Int, Int, Int)),
) -> #(Model, Effect(Msg)) {
  case list.length(ink) < 2 {
    True -> #(Model(..model, inking: False, ink: []), effect.none())
    False -> {
      let source = ink_source(ink, model.mirrors)
      let model = remember_source(model, source)
      let speed = case model.speed >. 0.0 {
        True -> model.speed
        False -> 1.0
      }
      let #(error, drawn) = evaluate(model.shape_slider, source)
      let model =
        Model(
          ..model,
          inking: False,
          ink: ink,
          error: error,
          speed: speed,
          notice: "Playing your stroke.",
        )
      #(
        model,
        effect.batch([
          editor.mount(source, SetCode),
          effect.from(fn(_) { render.set_speed(speed) }),
          restart_clock(),
          drawn,
          save_library(model),
        ]),
      )
    }
  }
}

fn add_sample(
  ink: List(#(Int, Int, Int)),
  x: Int,
  y: Int,
  ms: Int,
) -> List(#(Int, Int, Int)) {
  case list.last(ink) {
    Error(_) -> [#(x, y, ms)]
    Ok(#(px, py, _)) -> {
      let dx = x - px
      let dy = y - py
      case dx * dx + dy * dy < 16 {
        True -> ink
        False -> list.append(ink, [#(x, y, ms)])
      }
    }
  }
}

fn finish_sample(
  ink: List(#(Int, Int, Int)),
  x: Int,
  y: Int,
  ms: Int,
) -> List(#(Int, Int, Int)) {
  case list.last(ink) {
    Error(_) -> [#(x, y, ms)]
    Ok(#(px, py, _)) -> {
      let dx = x - px
      let dy = y - py
      case dx * dx + dy * dy < 4 {
        True -> ink
        False -> list.append(ink, [#(x, y, ms)])
      }
    }
  }
}

fn ink_source(ink: List(#(Int, Int, Int)), mirrors: Int) -> String {
  "fn draw(shape_slider: Int) -> List(Path) {\n  [\n"
  <> ink_lines(ink, mirrors)
  <> "  ]\n}\n"
}

fn ink_lines(samples: List(#(Int, Int, Int)), mirrors: Int) -> String {
  case samples {
    [#(x1, y1, t1), #(x2, y2, t2), ..rest] -> {
      let start = t1 / 100
      let finish = t2 / 100
      let end = case finish > start {
        True -> finish
        False -> start + 1
      }
      let #(red, green, blue, thickness) =
        render.gesture_ink(x1, y1, t1, x2, y2, t2)
      "    Path(Kaleidoscope(ColorLine(Point("
      <> int.to_string(x1)
      <> ", "
      <> int.to_string(y1)
      <> "), Point("
      <> int.to_string(x2)
      <> ", "
      <> int.to_string(y2)
      <> "), "
      <> int.to_string(red)
      <> ", "
      <> int.to_string(green)
      <> ", "
      <> int.to_string(blue)
      <> "), "
      <> int.to_string(mirrors)
      <> "), "
      <> int.to_string(start)
      <> ", "
      <> int.to_string(end)
      <> ", "
      <> int.to_string(thickness)
      <> "),\n"
      <> ink_lines([#(x2, y2, t2), ..rest], mirrors)
    }
    _ -> ""
  }
}

fn remember_removed(removed: List(String), name: String) -> List(String) {
  case list.contains(removed, name) {
    True -> removed
    False -> list.append(removed, [name])
  }
}

// The drawing that should be open after `name` is removed: the one that
// followed it, or the new last drawing when the last one was removed.
fn drawing_after(
  drawings: List(Drawing),
  name: String,
  rest: List(Drawing),
) -> Drawing {
  let index = drawing_index(drawings, name, 0)
  case list.drop(rest, index) {
    [next, ..] -> next
    [] ->
      case list.last(rest) {
        Ok(next) -> next
        Error(_) -> Drawing("drawing", blank_code)
      }
  }
}

fn drawing_index(drawings: List(Drawing), name: String, index: Int) -> Int {
  case drawings {
    [] -> index
    [drawing, ..rest] ->
      case drawing.name == name {
        True -> index
        False -> drawing_index(rest, name, index + 1)
      }
  }
}

fn open_drawing(
  model: Model,
  name: String,
  source: String,
  drawings: List(Drawing),
  notice: String,
) -> #(Model, Effect(Msg)) {
  let #(error, drawn) = evaluate(model.shape_slider, source)
  let model =
    Model(
      ..model,
      drawings: drawings,
      current: name,
      source: source,
      error: error,
      notice: notice,
      ink: [],
      inking: False,
    )
  #(
    model,
    effect.batch([
      editor.mount(source, SetCode),
      restart_clock(),
      drawn,
      save_library(model),
    ]),
  )
}

fn format_speed(rate: Float) -> String {
  let tenths = float.round(float.absolute_value(rate) *. 10.0)
  let text = int.to_string(tenths / 10) <> "." <> int.to_string(tenths % 10)
  case rate <. 0.0 {
    True -> "-" <> text
    False -> text
  }
}

// A range input reports "2" and "-1" as well as "1.5". float.parse only accepts
// a decimal point, so whole-number rates are read as ints.
fn parse_speed(text: String) -> Result(Float, Nil) {
  use rate <- result.try(parse_rate(text))
  let rate = float.clamp(rate, min: speed_min, max: speed_max)
  let tenths = float.round(rate *. 10.0)
  Ok(int.to_float(tenths) /. 10.0)
}

fn parse_rate(text: String) -> Result(Float, Nil) {
  case float.parse(text) {
    Ok(rate) -> Ok(rate)
    Error(_) ->
      case int.parse(text) {
        Ok(n) -> Ok(int.to_float(n))
        Error(_) -> Error(Nil)
      }
  }
}

fn parse_shape(text: String) -> Result(Int, Nil) {
  case int.parse(text) {
    Ok(n) -> Ok(n)
    Error(_) ->
      case float.parse(text) {
        Ok(x) -> Ok(float.round(x))
        Error(_) -> Error(Nil)
      }
  }
}

// ── Init ───────────────────────────────────────────────────────────────────────

pub fn init(_flags: Nil) -> #(Model, Effect(Msg)) {
  let #(current, drawings, removed) = data.load_library()
  let source = source_named(drawings, current)
  let shape_slider = 50
  let #(error, drawn) = evaluate(shape_slider, source)
  let model =
    Model(
      drawings: drawings,
      current: current,
      source: source,
      code_open: True,
      shape_slider: shape_slider,
      speed: 1.0,
      error: error,
      notice: "",
      mirrors: 8,
      tracing: False,
      inking: False,
      ink: [],
      removed: removed,
      lamp: light.initial(),
    )
  #(
    model,
    effect.batch([
      editor.mount(source, SetCode),
      effect.from(fn(_) { render.set_speed(1.0) }),
      restart_clock(),
      drawn,
    ]),
  )
}

// ── Update ─────────────────────────────────────────────────────────────────────

pub fn update(model: Model, msg: Msg) -> #(Model, Effect(Msg)) {
  case msg {
    ToggleCode -> #(Model(..model, code_open: !model.code_open), effect.none())

    // After each keystroke, keep the open drawing's source, animate it, and
    // store the library. The clock is left alone (see restart_clock).
    SetCode(text) -> {
      let model = remember_source(model, text)
      let model = Model(..model, notice: "", ink: [], inking: False)
      let #(error, drawn) = evaluate(model.shape_slider, text)
      let model = Model(..model, error: error)
      #(model, effect.batch([drawn, save_library(model)]))
    }

    SetShape(text) ->
      case parse_shape(text) {
        Error(_) -> #(model, effect.none())
        Ok(n) -> {
          let n = int.clamp(n, min: shape_min, max: shape_max)
          let model = Model(..model, shape_slider: n)
          let #(error, drawn) = evaluate(n, model.source)
          #(Model(..model, error: error), drawn)
        }
      }

    SetSpeed(text) ->
      case parse_speed(text) {
        Error(_) -> #(model, effect.none())
        Ok(speed) -> #(
          Model(..model, speed: speed),
          effect.from(fn(_) { render.set_speed(speed) }),
        )
      }

    OpenDrawing(name) ->
      case name == model.current {
        True -> #(model, effect.none())
        False ->
          case list.find(model.drawings, fn(drawing) { drawing.name == name }) {
            Error(_) -> #(model, effect.none())
            Ok(drawing) ->
              open_drawing(
                model,
                drawing.name,
                drawing.source,
                model.drawings,
                "",
              )
          }
      }

    NewDrawing -> #(
      model,
      effect.from(fn(dispatch) {
        case string.trim(data.prompt_drawing_name()) {
          "" -> Nil
          name -> dispatch(CreateDrawing(name))
        }
      }),
    )

    CreateDrawing(name) -> {
      let name = string.trim(name)
      case name == "" {
        True -> #(model, effect.none())
        False ->
          case list.find(model.drawings, fn(drawing) { drawing.name == name }) {
            Ok(_) -> #(
              Model(
                ..model,
                notice: "A drawing named \"" <> name <> "\" already exists.",
              ),
              effect.none(),
            )
            Error(_) ->
              open_drawing(
                Model(
                  ..model,
                  removed: list.filter(model.removed, fn(kept) { kept != name }),
                ),
                name,
                default_code,
                list.append(model.drawings, [Drawing(name, default_code)]),
                "Created \"" <> name <> "\".",
              )
          }
      }
    }

    Save -> #(
      Model(..model, notice: "Saved \"" <> model.current <> "\"."),
      save_library(model),
    )

    RenameDrawing -> #(
      model,
      effect.from(fn(dispatch) {
        case string.trim(data.prompt_rename(model.current)) {
          "" -> Nil
          name -> dispatch(ApplyRename(name))
        }
      }),
    )

    ApplyRename(name) -> {
      let name = string.trim(name)
      case name == "" || name == model.current {
        True -> #(model, effect.none())
        False ->
          case list.find(model.drawings, fn(drawing) { drawing.name == name }) {
            Ok(_) -> #(
              Model(
                ..model,
                notice: "A drawing named \"" <> name <> "\" already exists.",
              ),
              effect.none(),
            )
            Error(_) -> {
              let drawings =
                list.map(model.drawings, fn(drawing) {
                  case drawing.name == model.current {
                    True -> Drawing(..drawing, name: name)
                    False -> drawing
                  }
                })
              let model =
                Model(
                  ..model,
                  drawings: drawings,
                  current: name,
                  notice: "Renamed to \"" <> name <> "\".",
                )
              #(model, save_library(model))
            }
          }
      }
    }

    DeleteDrawing -> #(
      model,
      effect.from(fn(dispatch) {
        case data.confirm_delete(model.current) {
          True -> dispatch(RemoveDrawing)
          False -> Nil
        }
      }),
    )

    RemoveDrawing -> {
      let name = model.current
      let model = Model(..model, removed: remember_removed(model.removed, name))
      case list.filter(model.drawings, fn(drawing) { drawing.name != name }) {
        [] ->
          open_drawing(
            model,
            "drawing",
            blank_code,
            [Drawing("drawing", blank_code)],
            "Deleted \"" <> name <> "\".",
          )
        rest -> {
          let next = drawing_after(model.drawings, name, rest)
          open_drawing(
            model,
            next.name,
            next.source,
            rest,
            "Deleted \"" <> name <> "\".",
          )
        }
      }
    }

    ClearDrawing -> {
      let model = remember_source(model, blank_code)
      let model =
        Model(
          ..model,
          error: "",
          notice: "Cleared \"" <> model.current <> "\".",
          ink: [],
          inking: False,
        )
      #(
        model,
        effect.batch([
          editor.mount(blank_code, SetCode),
          restart_clock(),
          show_paths([]),
          save_library(model),
        ]),
      )
    }

    // Play again from an empty canvas, going forward. A pause or a rewind would
    // otherwise sit on a blank frame, so those rates become their forward speed.
    Replay -> {
      let speed = float.absolute_value(model.speed)
      let speed = case speed == 0.0 {
        True -> 1.0
        False -> speed
      }
      #(
        Model(..model, speed: speed),
        effect.from(fn(_) {
          render.set_speed(speed)
          render.reset_clock()
        }),
      )
    }

    ToggleTrace -> {
      let tracing = !model.tracing
      let lamp = case tracing {
        True -> light.Scene(..model.lamp, on: False)
        False -> model.lamp
      }
      #(
        Model(..model, tracing: tracing, inking: False, lamp: lamp),
        effect.batch([
          trace.set_tracing(tracing, Ink),
          guides.sync(tracing, model.mirrors),
          light.sync(lamp, LightEvent),
        ]),
      )
    }

    ToggleLight -> {
      let on = !model.lamp.on
      let lamp = case on {
        True ->
          light.Scene(
            ..model.lamp,
            on: True,
            playing: True,
            play: model.lamp.play + 1,
            drag: "none",
            draft: [],
          )
        False ->
          light.Scene(
            ..model.lamp,
            on: False,
            playing: False,
            drag: "none",
            draft: [],
          )
      }
      #(
        Model(..model, lamp: lamp, tracing: False, inking: False),
        effect.batch([
          trace.set_tracing(False, Ink),
          guides.sync(False, model.mirrors),
          light.sync(lamp, LightEvent),
        ]),
      )
    }

    LaserReplay -> {
      case model.lamp.on {
        False -> #(model, effect.none())
        True -> {
          let lamp = light.replay(model.lamp)
          #(Model(..model, lamp: lamp), light.sync(lamp, LightEvent))
        }
      }
    }

    LaserPause -> {
      case model.lamp.on {
        False -> #(model, effect.none())
        True -> {
          let lamp = case model.lamp.playing {
            True -> light.pause(model.lamp)
            False -> light.resume(model.lamp)
          }
          #(Model(..model, lamp: lamp), light.sync(lamp, LightEvent))
        }
      }
    }

    SetBeamSpeed(text) -> {
      case int.parse(text) {
        Error(_) -> #(model, effect.none())
        Ok(n) -> {
          let lamp =
            light.Scene(..model.lamp, beam: int.clamp(n, min: 1, max: 10))
          #(Model(..model, lamp: lamp), light.sync(lamp, LightEvent))
        }
      }
    }

    SetBeamFade(text) -> {
      case int.parse(text) {
        Error(_) -> #(model, effect.none())
        Ok(n) -> {
          let lamp =
            light.Scene(..model.lamp, fade: int.clamp(n, min: 0, max: 10))
          #(Model(..model, lamp: lamp), light.sync(lamp, LightEvent))
        }
      }
    }

    SetBeamAim(text) -> {
      case int.parse(text) {
        Error(_) -> #(model, effect.none())
        Ok(n) -> {
          let lamp =
            light.Scene(
              ..model.lamp,
              aim: int.to_float(int.clamp(n, min: 0, max: 359)),
            )
          #(Model(..model, lamp: lamp), light.sync(lamp, LightEvent))
        }
      }
    }

    SetBeamColor(name) -> {
      let lamp = light.Scene(..model.lamp, color: beam_color(name))
      #(Model(..model, lamp: lamp), light.sync(lamp, LightEvent))
    }

    SetLightTool(name) -> {
      let lamp =
        light.Scene(
          ..model.lamp,
          tool: light.tool_from(name),
          drag: "none",
          draft: [],
        )
      #(Model(..model, lamp: lamp), light.sync(lamp, LightEvent))
    }

    LightEvent(kind, shape, x, y) -> {
      case model.lamp.on {
        False -> #(model, effect.none())
        True -> {
          let lamp = light.on_event(model.lamp, kind, shape, x, y)
          #(Model(..model, lamp: lamp), light.sync(lamp, LightEvent))
        }
      }
    }

    SetMirrors(text) ->
      case int.parse(text) {
        Error(_) -> #(model, effect.none())
        Ok(n) -> {
          let mirrors = int.clamp(n, min: mirror_min, max: mirror_max)
          let model = Model(..model, mirrors: mirrors)
          let guides_fx = guides.sync(model.tracing, mirrors)
          case model.ink {
            [] -> #(model, guides_fx)
            ink ->
              case model.inking {
                True -> #(
                  model,
                  effect.batch([show_ink(ink, mirrors, True), guides_fx]),
                )
                False -> {
                  let #(model, played) = play_ink(model, ink)
                  #(model, effect.batch([played, guides_fx]))
                }
              }
          }
        }
      }

    Ink(x, y, ms, done) ->
      case model.tracing {
        False -> #(model, effect.none())
        True -> {
          let ink = case model.inking {
            False -> [#(x, y, ms)]
            True ->
              case done == 1 {
                True -> finish_sample(model.ink, x, y, ms)
                False -> add_sample(model.ink, x, y, ms)
              }
          }
          case done == 1 {
            True -> play_ink(Model(..model, inking: False), ink)
            False -> #(
              Model(..model, inking: True, ink: ink),
              show_ink(ink, model.mirrors, True),
            )
          }
        }
      }
  }
}

// ── View ──────────────────────────────────────────────────────────────────
//
// Two side-by-side panes: the code editor on the left and the animation on
// the right. The code column can be hidden to expand the right pane.

pub fn view(model: Model) -> Element(Msg) {
  let app_class = case model.code_open {
    True -> "app"
    False -> "app code-hidden"
  }
  // The code column still exists even when hidden (CSS collapses it) so the
  // mounted CodeMirror editor keeps its state across show/hide.
  html.div([attr.class(app_class)], [
    html.div([attr.class("code-col")], [
      editor.view_panel(ToggleCode),
    ]),
    view_anim(model),
  ])
}

fn view_anim(model: Model) -> Element(Msg) {
  let canvas_class = case model.tracing {
    True -> "canvas tracing"
    False -> "canvas"
  }
  html.div([attr.class("canvas-area")], [
    view_reveal_code(model),
    html.canvas([attr.id("animation-canvas"), attr.class(canvas_class)]),
    view_mirror_guides(model),
    view_light_canvas(model),
    view_trace_hint(model),
    view_light_hint(model),
    view_error(model),
    view_controls(model),
  ])
}

fn view_mirror_guides(model: Model) -> Element(Msg) {
  case model.tracing {
    False -> element.none()
    True ->
      html.canvas([
        attr.id("mirror-guides"),
        attr.class("mirror-guides"),
        attr.attribute("aria-hidden", "true"),
      ])
  }
}

fn view_light_canvas(model: Model) -> Element(Msg) {
  case model.lamp.on {
    False -> element.none()
    True ->
      html.canvas([
        attr.id("light-canvas"),
        attr.class("light-canvas " <> light.tool_name(model.lamp.tool)),
        attr.attribute("aria-label", "Laser and mirrors"),
      ])
  }
}

fn view_light_hint(model: Model) -> Element(Msg) {
  case model.lamp.on {
    False -> element.none()
    True ->
      html.div([attr.class("trace-hint")], [
        html.text(
          "Drag the laser to move it and the ring to aim it, or use Rotate. Speed is how fast the beam runs, and Fade is how quickly the trail behind it disappears. The glow stops at a mirror instead of crossing it.",
        ),
      ])
  }
}

fn view_trace_hint(model: Model) -> Element(Msg) {
  case model.tracing {
    False -> element.none()
    True ->
      html.div([attr.class("trace-hint")], [
        html.text("Dotted lines are the mirrors. Draw, then release to play."),
      ])
  }
}

fn view_error(model: Model) -> Element(Msg) {
  case model.error {
    "" -> element.none()
    message ->
      html.div([attr.class("draw-error"), attr.attribute("role", "alert")], [
        html.text(message),
      ])
  }
}

fn view_controls(model: Model) -> Element(Msg) {
  html.div([attr.class("controls")], [
    html.label([attr.class("control")], [
      html.span([], [html.text("Drawing")]),
      html.select(
        [
          attr.class("drawing-select"),
          attr.attribute("data-test-id", "drawing-select"),
          event.on_change(OpenDrawing),
        ],
        list.map(model.drawings, fn(drawing) {
          html.option(
            [
              attr.value(drawing.name),
              attr.selected(drawing.name == model.current),
            ],
            drawing.name,
          )
        }),
      ),
    ]),
    html.button(
      [
        attr.class("icon-btn"),
        attr.type_("button"),
        attr.attribute("title", "Create a named drawing"),
        event.on_click(NewDrawing),
      ],
      [html.text("New")],
    ),
    html.button(
      [
        attr.class("icon-btn"),
        attr.type_("button"),
        attr.attribute("title", "Save every drawing in this browser"),
        event.on_click(Save),
      ],
      [html.text("Save")],
    ),
    html.button(
      [
        attr.class("icon-btn"),
        attr.type_("button"),
        attr.attribute("title", "Rename the current drawing"),
        event.on_click(RenameDrawing),
      ],
      [html.text("Rename")],
    ),
    html.button(
      [
        attr.class("icon-btn"),
        attr.type_("button"),
        attr.attribute("title", "Delete the current drawing"),
        event.on_click(DeleteDrawing),
      ],
      [html.text("Delete")],
    ),
    html.button(
      [
        attr.class("icon-btn"),
        attr.type_("button"),
        attr.attribute("title", "Clear the current drawing"),
        event.on_click(ClearDrawing),
      ],
      [html.text("Clear")],
    ),
    html.label([attr.class("control")], [
      html.span([], [
        html.text("Shape " <> int.to_string(model.shape_slider)),
      ]),
      html.input([
        attr.type_("range"),
        attr.min(int.to_string(shape_min)),
        attr.max(int.to_string(shape_max)),
        attr.step("1"),
        attr.value(int.to_string(model.shape_slider)),
        attr.attribute("data-test-id", "shape-slider"),
        attr.attribute("aria-label", "Shape"),
        event.on_input(SetShape),
      ]),
    ]),
    html.label([attr.class("control")], [
      html.span([], [html.text("Speed " <> format_speed(model.speed) <> "×")]),
      html.input([
        attr.type_("range"),
        attr.min(format_speed(speed_min)),
        attr.max(format_speed(speed_max)),
        attr.step("0.1"),
        attr.value(format_speed(model.speed)),
        attr.attribute("data-test-id", "speed-slider"),
        attr.attribute("aria-label", "Speed"),
        event.on_input(SetSpeed),
      ]),
    ]),
    html.button(
      [
        attr.class(case model.tracing {
          True -> "icon-btn tracing-on"
          False -> "icon-btn"
        }),
        attr.type_("button"),
        attr.attribute("title", "Draw a stroke and mirror it"),
        event.on_click(ToggleTrace),
      ],
      [
        html.text(case model.tracing {
          True -> "Drawing"
          False -> "Draw"
        }),
      ],
    ),
    html.label([attr.class("control")], [
      html.span([], [html.text("Mirrors " <> int.to_string(model.mirrors))]),
      html.input([
        attr.type_("range"),
        attr.min(int.to_string(mirror_min)),
        attr.max(int.to_string(mirror_max)),
        attr.step("1"),
        attr.value(int.to_string(model.mirrors)),
        attr.attribute("aria-label", "Mirrors"),
        event.on_input(SetMirrors),
      ]),
    ]),
    html.button(
      [
        attr.class("icon-btn"),
        attr.type_("button"),
        attr.attribute(
          "title",
          "Play again from the start. Editing keeps the current time.",
        ),
        event.on_click(Replay),
      ],
      [html.text("Replay")],
    ),
    view_notice(model),
    view_light_section(model),
  ])
}

fn view_light_section(model: Model) -> Element(Msg) {
  html.div([attr.class("light-section")], [
    html.span([attr.class("section-label")], [html.text("Laser")]),
    html.button(
      [
        attr.class(case model.lamp.on {
          True -> "icon-btn light-on"
          False -> "icon-btn"
        }),
        attr.type_("button"),
        attr.attribute("title", "Bounce a laser off mirrors"),
        event.on_click(ToggleLight),
      ],
      [
        html.text(case model.lamp.on {
          True -> "Firing"
          False -> "Laser"
        }),
      ],
    ),
    view_light_tools(model),
  ])
}

fn view_light_tools(model: Model) -> Element(Msg) {
  case model.lamp.on {
    False -> element.none()
    True ->
      html.div([attr.class("light-tools")], [
        html.button(
          [
            attr.class("icon-btn"),
            attr.type_("button"),
            attr.attribute(
              "title",
              "Start this laser trace again from the laser",
            ),
            event.on_click(LaserReplay),
          ],
          [html.text("Replay")],
        ),
        html.button(
          [
            attr.class(case model.lamp.playing {
              True -> "icon-btn"
              False -> "icon-btn tool-on"
            }),
            attr.type_("button"),
            attr.attribute("title", case model.lamp.playing {
              True -> "Stop the trace where it is"
              False -> "Continue the trace"
            }),
            event.on_click(LaserPause),
          ],
          [
            html.text(case model.lamp.playing {
              True -> "Pause"
              False -> "Resume"
            }),
          ],
        ),
        html.label([attr.class("control")], [
          html.span([], [html.text("Speed " <> int.to_string(model.lamp.beam))]),
          html.input([
            attr.type_("range"),
            attr.min("1"),
            attr.max("10"),
            attr.step("1"),
            attr.value(int.to_string(model.lamp.beam)),
            attr.attribute("aria-label", "Laser speed"),
            event.on_input(SetBeamSpeed),
          ]),
        ]),
        html.label([attr.class("control")], [
          html.span([], [html.text("Fade " <> int.to_string(model.lamp.fade))]),
          html.input([
            attr.type_("range"),
            attr.min("0"),
            attr.max("10"),
            attr.step("1"),
            attr.value(int.to_string(model.lamp.fade)),
            attr.attribute("aria-label", "Laser fade"),
            event.on_input(SetBeamFade),
          ]),
        ]),
        html.label([attr.class("control")], [
          html.span([], [
            html.text(
              "Rotate " <> int.to_string(shown_aim(model.lamp.aim)) <> "°",
            ),
          ]),
          html.input([
            attr.type_("range"),
            attr.min("0"),
            attr.max("359"),
            attr.step("1"),
            attr.value(int.to_string(shown_aim(model.lamp.aim))),
            attr.attribute("aria-label", "Laser rotation"),
            event.on_input(SetBeamAim),
          ]),
        ]),
        html.span([attr.class("laser-colors")], [
          laser_swatch(model, "red", "#ff2a2a", "Red"),
          laser_swatch(model, "orange", "#ff7814", "Orange"),
          laser_swatch(model, "gold", "#ffc428", "Gold"),
          laser_swatch(model, "green", "#28d25a", "Green"),
          laser_swatch(model, "cyan", "#1ec4dc", "Cyan"),
          laser_swatch(model, "blue", "#3c78ff", "Blue"),
          laser_swatch(model, "violet", "#aa50ff", "Violet"),
          laser_swatch(model, "white", "#f5f5ff", "White"),
        ]),
        light_tool_button(
          model,
          "move",
          "Move",
          "Drag the laser, its aim ring, or a mirror",
        ),
        light_tool_button(model, "draw", "Free draw", "Draw a mirror"),
        light_tool_button(model, "erase", "Erase", "Erase a mirror"),
      ])
  }
}

fn laser_swatch(
  model: Model,
  name: String,
  swatch: String,
  label: String,
) -> Element(Msg) {
  let on = model.lamp.color == name
  html.button(
    [
      attr.class(case on {
        True -> "laser-swatch on"
        False -> "laser-swatch"
      }),
      attr.type_("button"),
      attr.style("background", swatch),
      attr.attribute("title", label),
      attr.attribute("aria-label", "Laser color " <> label),
      attr.attribute("aria-pressed", case on {
        True -> "true"
        False -> "false"
      }),
      event.on_click(SetBeamColor(name)),
    ],
    [],
  )
}

fn shown_aim(aim: Float) -> Int {
  let n = float.round(aim)
  case n >= 360 {
    True -> 0
    False ->
      case n < 0 {
        True -> 0
        False -> n
      }
  }
}

fn beam_color(name: String) -> String {
  case name {
    "orange" | "gold" | "green" | "cyan" | "blue" | "violet" | "white" -> name
    _ -> "red"
  }
}

fn light_tool_button(
  model: Model,
  name: String,
  label: String,
  title: String,
) -> Element(Msg) {
  let on = light.tool_name(model.lamp.tool) == name
  html.button(
    [
      attr.class(case on {
        True -> "icon-btn tool-on"
        False -> "icon-btn"
      }),
      attr.type_("button"),
      attr.attribute("title", title),
      event.on_click(SetLightTool(name)),
    ],
    [html.text(label)],
  )
}

fn view_notice(model: Model) -> Element(Msg) {
  case model.notice {
    "" -> element.none()
    message -> html.span([attr.class("notice")], [html.text(message)])
  }
}

// The button that brings the code column back, overlaid on the top-left of the
// right pane. Nothing is rendered while the column is already showing (its own
// header holds the button that hides it).
fn view_reveal_code(model: Model) -> Element(Msg) {
  case model.code_open {
    True -> element.none()
    False ->
      html.button(
        [
          attr.class("icon-btn reveal-code"),
          attr.type_("button"),
          attr.attribute("title", "Show code"),
          event.on_click(ToggleCode),
        ],
        [html.text("⟩")],
      )
  }
}

// ── Main ───────────────────────────────────────────────────────────────────────

pub fn main() -> Nil {
  let app = lustre.application(init, update, view)
  let assert Ok(_) = lustre.start(app, "#app", Nil)
  Nil
}
