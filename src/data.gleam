//// The library of saved drawings. A drawing is a name and the source of its draw
//// function. The whole library is one localStorage string, so the code the user
//// typed is stored as text and is still there after the page is closed.

import examples
import gleam/dynamic/decode
import gleam/json
import gleam/list

// ── localStorage (data_ffi.mjs) ───────────────────────────────────────────────

/// The string stored in localStorage under key, or an Error if there isn't one.
@external(javascript, "./data_ffi.mjs", "storageGet")
pub fn storage_get(key: String) -> Result(String, Nil)

/// Store value in localStorage under key, replacing anything already there. If that
/// isn't possible, this logs the reason to the browser console.
@external(javascript, "./data_ffi.mjs", "storageSet")
pub fn storage_set(key: String, value: String) -> Nil

// ── The new-drawing prompt (data_ffi.mjs) ─────────────────────────────────────

/// Prompt the user to name a new drawing; "" (empty string) means they
/// cancelled or left it blank.
@external(javascript, "./data_ffi.mjs", "promptDrawingName")
pub fn prompt_drawing_name() -> String

/// Ask for a new name for the drawing that is open. The current name is filled
/// in. An empty string means the user cancelled.
@external(javascript, "./data_ffi.mjs", "promptRename")
pub fn prompt_rename(current: String) -> String

/// Ask whether to delete the named drawing. False means the user cancelled.
@external(javascript, "./data_ffi.mjs", "confirmDelete")
pub fn confirm_delete(name: String) -> Bool

// ── The saved library ─────────────────────────────────────────────────────────

/// One named drawing. `source` is the draw-function text, kept verbatim.
pub type Drawing {
  Drawing(name: String, source: String)
}

// One key holds every drawing and which one is open.
const library_key = "animator.library"

/// The library to open, and the name of the drawing that was open.
///
/// A saved library is restored as it was, including the open drawing. When
/// nothing usable is stored, the menu starts with `examples.all`.
pub fn load_library() -> #(String, List(Drawing), List(String)) {
  case storage_get(library_key) {
    Error(_) -> starter_library()
    Ok(stored) ->
      case json.parse(stored, library_decoder()) {
        Error(_) -> starter_library()
        Ok(#(current, drawings, removed)) ->
          case list.filter(drawings, fn(drawing) { drawing.name != "" }) {
            [] -> starter_library()
            kept -> {
              let kept = add_missing_examples(kept, removed)
              #(opened_name(current, kept), kept, removed)
            }
          }
      }
  }
}

/// Replace the saved library. Each drawing's source is written as text, so a
/// search of localStorage finds the code the user typed. `removed` names are
/// examples the user deleted, so a later load does not put them back.
pub fn save_library(
  current: String,
  drawings: List(Drawing),
  removed: List(String),
) -> Nil {
  storage_set(library_key, encode_library(drawings, current, removed))
}

fn starter_library() -> #(String, List(Drawing), List(String)) {
  case examples_drawings() {
    [first, ..] as drawings -> #(first.name, drawings, [])
    [] -> #("", [], [])
  }
}

// Examples added after a library was first saved, such as the rosette, join
// the menu without replacing a drawing the user already has. Names in
// `removed` stay gone.
fn add_missing_examples(
  drawings: List(Drawing),
  removed: List(String),
) -> List(Drawing) {
  let extras =
    list.filter(examples_drawings(), fn(example) {
      list.all(drawings, fn(drawing) { drawing.name != example.name })
      && !list.contains(removed, example.name)
    })
  list.append(drawings, extras)
}

fn examples_drawings() -> List(Drawing) {
  list.map(examples.all, fn(example) { Drawing(example.0, example.1) })
}

fn opened_name(current: String, drawings: List(Drawing)) -> String {
  case list.find(drawings, fn(drawing) { drawing.name == current }) {
    Ok(_) -> current
    Error(_) ->
      case drawings {
        [first, ..] -> first.name
        [] -> current
      }
  }
}

fn library_decoder() -> decode.Decoder(#(String, List(Drawing), List(String))) {
  use current <- decode.field("current", decode.string)
  use drawings <- decode.field("drawings", decode.list(drawing_decoder()))
  use removed <- decode.optional_field("removed", [], decode.list(decode.string))
  decode.success(#(current, drawings, removed))
}

fn drawing_decoder() -> decode.Decoder(Drawing) {
  use name <- decode.field("name", decode.string)
  use source <- decode.field("source", decode.string)
  decode.success(Drawing(name:, source:))
}

fn encode_library(
  drawings: List(Drawing),
  current: String,
  removed: List(String),
) -> String {
  json.object([
    #("current", json.string(current)),
    #(
      "drawings",
      json.array(
        from: drawings,
        of: fn(drawing) {
          json.object([
            #("name", json.string(drawing.name)),
            #("source", json.string(drawing.source)),
          ])
        },
      ),
    ),
    #("removed", json.array(from: removed, of: json.string)),
  ])
  |> json.to_string
}
