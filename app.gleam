//// Animator -- an application for program-generated drawings.

import builtins
import data.{type Library}
import drawing
import editor
import errors
import gleam/float
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import lustre
import lustre/attribute as attr
import lustre/effect.{type Effect}
import lustre/element.{type Element}
import lustre/element/html
import lustre/event
import parser
import render
import shape.{type Path}

/// Your app's public address, once you've deployed it in Problem 13, such as
/// "https://your-username.github.io/animator/".
pub const public_url = ""

/// Set to True if you would like your app's URL included in the course gallery.
pub const include_app_in_gallery = False

/// A link to your video from Problem 14, which anyone with the link can watch.
pub const video_url = ""

/// Set to True if you would like your video included in the course gallery.
pub const include_video_in_gallery = False

const default_code = "fn draw(shape_slider: Int) -> List(Path) {\n  []\n}\n"

pub type Kaleidoscope {
  Kaleidoscope(copies: Int, mirrored: Bool, sector_colors: Bool)
}

// ── Model ──────────────────────────────────────────────────────────────────────

pub type Model {
  Model(
    library: Library,
    // Whether the code editor is shown.
    code_open: Bool,
    shape_slider: Int,
    speed: Float,
    kaleidoscope: Kaleidoscope,
    error: Option(String),
  )
}

pub type Msg {
  SetCode(String)
  SelectDrawing(String)
  CreateDrawing(String)
  SetShape(String)
  SetSpeed(String)
  SetSymmetry(String)
  SetMirror(Bool)
  SetSectorColors(Bool)

  // Layout controls
  ToggleCode
}

// ── Init ───────────────────────────────────────────────────────────────────────

pub fn init(_flags: Nil) -> #(Model, Effect(Msg)) {
  show_drawing(Model(
    library: data.load(),
    code_open: True,
    shape_slider: 10,
    speed: 1.0,
    kaleidoscope: Kaleidoscope(copies: 0, mirrored: False, sector_colors: False),
    error: None,
  ))
}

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

// ── Update ─────────────────────────────────────────────────────────────────────

pub fn update(model: Model, msg: Msg) -> #(Model, Effect(Msg)) {
  case msg {
    ToggleCode -> #(Model(..model, code_open: !model.code_open), effect.none())

    // After each keystroke in the editor, evaluate user code and report errors.
    SetCode(text) -> {
      let library = data.set_source(model.library, text)
      let #(updated, drawing) = redraw(Model(..model, library:), restart: True)
      #(updated, effect.batch([save_library(library), drawing]))
    }
    SelectDrawing("") -> #(
      model,
      effect.from(fn(dispatch) {
        dispatch(CreateDrawing(data.prompt_drawing_name()))
      }),
    )
    SelectDrawing(name) ->
      case data.select(model.library, name) {
        Ok(library) -> switch_drawing(model, library)
        Error(Nil) -> #(model, effect.none())
      }
    CreateDrawing(name) ->
      case string.trim(name) {
        "" -> #(model, effect.none())
        name ->
          switch_drawing(
            model,
            data.open_or_create(model.library, name, default_code),
          )
      }
    SetShape(value) ->
      case int.parse(value) {
        Ok(shape_slider) ->
          redraw(Model(..model, shape_slider: shape_slider), restart: False)
        Error(Nil) -> #(model, effect.none())
      }
    SetSpeed(value) ->
      // Range inputs omit the decimal part for whole numbers.
      case
        float.parse(value)
        |> result.or(int.parse(value) |> result.map(int.to_float))
      {
        Ok(speed) -> #(
          Model(..model, speed: speed),
          effect.from(fn(_) { render.set_speed(speed) }),
        )
        Error(Nil) -> #(model, effect.none())
      }
    SetSymmetry(value) ->
      case int.parse(value) {
        Ok(copies) ->
          change_kaleidoscope(model, Kaleidoscope(..model.kaleidoscope, copies:))
        Error(Nil) -> #(model, effect.none())
      }
    SetMirror(mirrored) ->
      change_kaleidoscope(model, Kaleidoscope(..model.kaleidoscope, mirrored:))
    SetSectorColors(sector_colors) ->
      change_kaleidoscope(
        model,
        Kaleidoscope(..model.kaleidoscope, sector_colors:),
      )
  }
}

fn change_kaleidoscope(
  model: Model,
  settings: Kaleidoscope,
) -> #(Model, Effect(Msg)) {
  #(
    Model(..model, kaleidoscope: settings),
    effect.from(fn(_) {
      render.set_kaleidoscope(
        settings.copies,
        settings.mirrored,
        settings.sector_colors,
      )
    }),
  )
}

fn switch_drawing(model: Model, library: Library) -> #(Model, Effect(Msg)) {
  let #(updated, show) = show_drawing(Model(..model, library:))
  #(updated, effect.batch([save_library(library), show]))
}

fn save_library(library: Library) -> Effect(Msg) {
  effect.from(fn(_) { data.save(library) })
}

fn show_drawing(model: Model) -> #(Model, Effect(Msg)) {
  let source = data.active_source(model.library)
  let #(updated, drawing) = redraw(model, restart: True)
  #(updated, effect.batch([editor.mount(source, SetCode), drawing]))
}

fn redraw(model: Model, restart restart_clock: Bool) -> #(Model, Effect(Msg)) {
  case run_source(model.shape_slider, data.active_source(model.library)) {
    Ok(paths) -> #(
      Model(..model, error: None),
      effect.from(fn(_) {
        let drawing =
          list.map(paths, fn(path) { render.render_path(path, "#cfe3ff") })
        render.set_drawing(drawing)
        case restart_clock {
          True -> render.reset_clock()
          False -> Nil
        }
      }),
    )
    Error(message) -> #(
      Model(..model, error: Some(message)),
      effect.from(fn(_) { render.set_drawing([]) }),
    )
  }
}

// ── View ──────────────────────────────────────────────────────────────────
//
// Two side-by-side panes: the code editor on the left and its rendered output on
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
    html.div([attr.class("preview")], [
      view_controls(model),
      view_kaleidoscope(model.kaleidoscope),
      view_anim(model),
    ]),
  ])
}

fn view_controls(model: Model) -> Element(Msg) {
  html.div([attr.class("animation-controls")], [
    view_drawing_select(model.library),
    html.label([], [
      html.text("Shape"),
      html.input([
        attr.type_("range"),
        attr.attribute("data-test-id", "shape-slider"),
        attr.min("0"),
        attr.max("100"),
        attr.step("1"),
        attr.value(int.to_string(model.shape_slider)),
        event.on_input(SetShape),
      ]),
    ]),
    html.label([], [
      html.text("Speed"),
      html.input([
        attr.type_("range"),
        attr.attribute("data-test-id", "speed-slider"),
        attr.min("-3"),
        attr.max("3"),
        attr.step("0.1"),
        attr.value(float.to_string(model.speed)),
        event.on_input(SetSpeed),
      ]),
    ]),
  ])
}

fn view_drawing_select(library: Library) -> Element(Msg) {
  let drawings =
    list.map(library.drawings, fn(entry) {
      let #(name, _) = entry
      html.option(
        [attr.value(name), attr.selected(name == library.active)],
        name,
      )
    })
  html.label([], [
    html.text("Drawing"),
    html.select(
      [
        attr.attribute("data-test-id", "drawing-select"),
        attr.value(library.active),
        event.on_change(SelectDrawing),
      ],
      list.append(drawings, [html.option([attr.value("")], "New drawing…")]),
    ),
  ])
}

fn view_kaleidoscope(settings: Kaleidoscope) -> Element(Msg) {
  let choices = [
    #(0, "Off"),
    #(4, "4 rotations"),
    #(6, "6 rotations"),
    #(8, "8 rotations"),
  ]
  let inactive = settings.copies == 0
  html.div([attr.class("animation-controls kaleidoscope-controls")], [
    html.label([], [
      html.text("Kaleidoscope"),
      html.select(
        [
          attr.value(int.to_string(settings.copies)),
          event.on_change(SetSymmetry),
        ],
        list.map(choices, fn(choice) {
          let #(copies, label) = choice
          html.option(
            [
              attr.value(int.to_string(copies)),
              attr.selected(copies == settings.copies),
            ],
            label,
          )
        }),
      ),
    ]),
    html.label([], [
      html.input([
        attr.type_("checkbox"),
        attr.checked(settings.mirrored),
        attr.disabled(inactive),
        event.on_check(SetMirror),
      ]),
      html.text("Mirror"),
    ]),
    html.label([], [
      html.input([
        attr.type_("checkbox"),
        attr.checked(settings.sector_colors),
        attr.disabled(inactive),
        event.on_check(SetSectorColors),
      ]),
      html.text("Sector colors"),
    ]),
  ])
}

fn view_anim(model: Model) -> Element(Msg) {
  html.div([attr.class("canvas-area")], [
    view_reveal_code(model),
    html.canvas([
      attr.id("animation-canvas"),
      attr.class("canvas"),
      attr.hidden(option.is_some(model.error)),
    ]),
    case model.error {
      None -> element.none()
      Some(message) ->
        html.pre([attr.class("output"), attr.role("alert")], [
          html.text(message),
        ])
    },
  ])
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
