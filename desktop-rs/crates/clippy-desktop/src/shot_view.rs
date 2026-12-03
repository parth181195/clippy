//! The screenshot editor window: the toolbar (Pen / Highlighter, four colours, the status, Undo,
//! Save, Copy) and the canvas. Port of 0.5's `shot/editor_view.dart` and the copy / save / close
//! half of `screenshot_flow.dart`. P and H pick the tool, 1–4 its colour, Ctrl Z / Ctrl Shift Z
//! (or Ctrl Y) undo and redo, Ctrl C copies, Ctrl S saves, Enter copies and closes; Esc closes,
//! asking again within 3 s when marks would be lost.

use std::cell::Cell;
use std::path::PathBuf;
use std::rc::Rc;
use std::sync::Arc;
use std::time::Duration;

use clippy_platform::WatchControl;
use gpui_kit::prelude::*;
use gpui_kit::{
    App, Bounds, ClickEvent, Context, ElementId, EventEmitter, FocusHandle, Focusable, ImageSource, KeyDownEvent, LineCap, LineJoin, MouseButton,
    MouseDownEvent, MouseMoveEvent, MouseUpEvent, ObjectFit, PathBuilder, PathStyle, Pixels, StrokeOptions, Window, canvas, div, img, point, px, rgb, rgba,
};

use crate::shot::{COLOURS, EditorModel, HIGHLIGHTER_ALPHA, PADDING, Status, TOOLBAR, Tool, annotated_path, render};
use crate::theme::alpha;
use crate::ui::{W4, W5, primary_btn, sans, text_btn, theme, tip};

/// What the editor tells the panel when it closes: the image history should keep (the last copy,
/// else the plain shot), which the panel stores unless incognito.
pub enum ShotEvent {
    Finished { png: Vec<u8>, copied: bool },
}

/// The shot an editor opens on.
pub struct Shot {
    pub png: Vec<u8>,
    pub size: (f32, f32),
    /// Canvas px per image px.
    pub scale: f32,
    pub preview: ImageSource,
    /// GNOME's saved file, which Ctrl S saves next to.
    pub original: Option<PathBuf>,
}

pub struct ShotEditor {
    focus: FocusHandle,
    pub model: EditorModel,
    png: Arc<Vec<u8>>,
    preview: ImageSource,
    original: Option<PathBuf>,
    origin: Rc<Cell<gpui_kit::Point<Pixels>>>,
    copied: Option<Vec<u8>>,
    saved_to: Option<PathBuf>,
    control: WatchControl,
    finished: bool,
    /// The first close asked again by the window's close, not by Esc.
    asked_by_close: bool,
    /// A token for the timer that clears a status, so an older timer leaves a newer one alone.
    status_token: u64,
}

impl EventEmitter<ShotEvent> for ShotEditor {}

impl Focusable for ShotEditor {
    fn focus_handle(&self, _: &App) -> FocusHandle {
        self.focus.clone()
    }
}

impl ShotEditor {
    pub fn new(shot: Shot, control: WatchControl, window: &mut Window, cx: &mut Context<Self>) -> ShotEditor {
        let focus = cx.focus_handle();
        window.focus(&focus, cx);
        // The window's own close (its ×, Alt F4) follows Esc's rule, never a quit.
        let this = cx.entity().downgrade();
        window.on_window_should_close(cx, move |window, cx| {
            this.update(cx, |e, cx| e.request_close(window, cx)).unwrap_or(true)
        });
        ShotEditor {
            focus,
            model: EditorModel::new(shot.size, shot.scale),
            png: Arc::new(shot.png),
            preview: shot.preview,
            original: shot.original,
            origin: Rc::new(Cell::new(point(px(0.0), px(0.0)))),
            copied: None,
            saved_to: None,
            control,
            finished: false,
            asked_by_close: false,
            status_token: 0,
        }
    }

    fn busy(&self) -> bool {
        matches!(self.model.status, Status::Busy(_))
    }

    /// A status that goes back to idle after `ms`, unless something replaced it.
    fn status_for(&mut self, status: Status, ms: u64, cx: &mut Context<Self>) {
        self.model.status = status.clone();
        self.status_token += 1;
        let token = self.status_token;
        cx.spawn(async move |this, cx| {
            cx.background_executor().timer(Duration::from_millis(ms)).await;
            let _ = this.update(cx, |e, cx| {
                if e.status_token == token && e.model.status == status {
                    e.model.status = Status::Idle;
                    cx.notify();
                }
            });
        })
        .detach();
        cx.notify();
    }

    /// The marks on the full-size shot, off the UI thread; with none, the original bytes.
    fn result(&self, cx: &mut Context<Self>) -> gpui_kit::Task<Option<Vec<u8>>> {
        let (png, strokes) = (self.png.clone(), self.model.finished().to_vec());
        cx.background_executor().spawn(async move { if strokes.is_empty() { Some(png.to_vec()) } else { render(&png, &strokes) } })
    }

    fn copy(&mut self, close: bool, window: &mut Window, cx: &mut Context<Self>) {
        if self.busy() {
            return; // a second Enter makes no second clip
        }
        let rev = self.model.revision();
        self.model.status = Status::Busy("Copying…".into());
        cx.notify();
        let task = self.result(cx);
        cx.spawn_in(window, async move |this, cx| {
            let out = task.await;
            let _ = this.update_in(cx, |e, w, cx| {
                let Some(png) = out else {
                    e.model.status = Status::Error("Couldn’t copy the screenshot".into());
                    return cx.notify();
                };
                // Clippy's own write: never captured.
                e.control.ignore_image(&png);
                if clippy_platform::write_image(&png).is_err() {
                    e.model.status = Status::Error("The clipboard is busy. Try again.".into());
                    return cx.notify();
                }
                e.copied = Some(png);
                if close {
                    return e.finish(w, cx);
                }
                e.model.mark_taken(Status::Idle, rev);
                e.status_for(Status::Copied, 2000, cx);
            });
        })
        .detach();
    }

    fn save(&mut self, cx: &mut Context<Self>) {
        if self.busy() {
            return;
        }
        // A later save in the session overwrites the first save's file.
        let path = self.saved_to.clone().unwrap_or_else(|| annotated_path(self.original.as_deref(), &clippy_platform::pictures_dir(), chrono::Local::now(), |p| p.exists()));
        let rev = self.model.revision();
        self.model.status = Status::Busy("Saving…".into());
        cx.notify();
        let task = self.result(cx);
        cx.spawn(async move |this, cx| {
            let out = task.await;
            let written = out.ok_or_else(|| "Couldn’t render the screenshot".to_string()).and_then(|png| {
                let part = path.with_extension("png.part");
                std::fs::create_dir_all(path.parent().unwrap_or(&path))
                    .and_then(|_| std::fs::write(&part, &png))
                    .and_then(|_| std::fs::rename(&part, &path))
                    .map_err(|e| {
                        let _ = std::fs::remove_file(&part);
                        format!("Couldn’t save: {e}")
                    })
            });
            let _ = this.update(cx, |e, cx| {
                match written {
                    Ok(()) => {
                        let name = path.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
                        e.saved_to = Some(path);
                        e.model.mark_taken(Status::Saved(format!("Saved to {name}")), rev);
                    }
                    Err(why) => e.model.status = Status::Error(why),
                }
                cx.notify();
            });
        })
        .detach();
    }

    /// Esc: closes at once with nothing unsaved; with marks, a second Esc within 3 s.
    fn escape(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        if !self.model.unsaved() || self.model.status == Status::ConfirmDiscard {
            return self.finish(window, cx);
        }
        self.asked_by_close = false;
        self.status_for(Status::ConfirmDiscard, 3000, cx);
    }

    /// The window's close: as Esc, saying "Close again" the first time with marks unsaved.
    fn request_close(&mut self, window: &mut Window, cx: &mut Context<Self>) -> bool {
        if self.finished {
            return true;
        }
        if self.busy() {
            return false;
        }
        if !self.model.unsaved() || self.model.status == Status::ConfirmDiscard {
            self.finishing(cx);
            return true;
        }
        let _ = window;
        self.asked_by_close = true;
        #[cfg(target_os = "linux")]
        clippy_platform::activate_window(crate::hwnd_of(window));
        self.status_for(Status::ConfirmDiscard, 3000, cx);
        false
    }

    /// History keeps what the capture leaves: the last copy, else the plain shot.
    fn finish(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        if self.finished {
            return;
        }
        self.finishing(cx);
        window.remove_window();
    }

    fn finishing(&mut self, cx: &mut Context<Self>) {
        self.finished = true;
        let copied = self.copied.take();
        cx.emit(ShotEvent::Finished { copied: copied.is_some(), png: copied.unwrap_or_else(|| self.png.to_vec()) });
        // GPUI keeps a decoded image until it's told.
        self.preview.remove_asset(cx);
    }

    fn on_key(&mut self, ev: &KeyDownEvent, window: &mut Window, cx: &mut Context<Self>) {
        if ev.is_held {
            return; // action keys never repeat
        }
        let ks = &ev.keystroke;
        let (ctrl, shift) = (ks.modifiers.control, ks.modifiers.shift);
        // While a copy or save renders, nothing else starts.
        if self.busy() {
            return;
        }
        match ks.key.as_str() {
            "escape" => self.escape(window, cx),
            "p" if !ctrl => self.model.tool = Tool::Pen,
            "h" if !ctrl => self.model.tool = Tool::Highlighter,
            k @ ("1" | "2" | "3" | "4") if !ctrl => self.model.set_colour(k.parse::<usize>().unwrap() - 1),
            "z" if ctrl && shift => self.model.redo(),
            "z" if ctrl => self.model.undo(),
            "y" if ctrl => self.model.redo(),
            "c" if ctrl => self.copy(false, window, cx),
            "s" if ctrl => self.save(cx),
            "enter" => self.copy(true, window, cx),
            _ => return,
        }
        cx.stop_propagation();
        cx.notify();
    }

    fn local(&self, p: gpui_kit::Point<Pixels>) -> (f32, f32) {
        let o = self.origin.get();
        (f32::from(p.x - o.x), f32::from(p.y - o.y))
    }
}

impl Render for ShotEditor {
    fn render(&mut self, window: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let _ = window;
        let t = theme(cx).clone();
        let m = &self.model;
        let warn = matches!(m.status, Status::ConfirmDiscard | Status::Error(_));
        let caption = match &m.status {
            Status::Idle => String::new(),
            Status::Busy(s) | Status::Saved(s) | Status::Error(s) => s.clone(),
            Status::Copied => "Copied".into(),
            Status::ConfirmDiscard if self.asked_by_close => "Close again to discard your marks".into(),
            Status::ConfirmDiscard => "Esc again to discard your marks".into(),
        };
        let tool_tab = |label: &'static str, tool: Tool, cx: &mut Context<Self>| {
            let on = self.model.tool == tool;
            div()
                .id(label)
                .h(px(28.0))
                .relative()
                .flex()
                .items_center()
                .cursor_pointer()
                .on_click(cx.listener(move |e, _: &ClickEvent, _, cx| {
                    e.model.tool = tool;
                    cx.notify();
                }))
                .child(sans(13.0, if on { W5 } else { W4 }, if on { t.fg } else { t.ink(t.t2) }).child(label))
                .when(on, |d| d.child(div().absolute().left_0().right_0().bottom_0().h(px(2.0)).bg(t.ring)))
        };
        let current = self.model.colour_index(self.model.tool);
        let swatches = div().flex().gap(px(4.0)).children(COLOURS.iter().enumerate().map(|(i, &c)| {
            div()
                .id(("swatch", i))
                .size(px(24.0))
                .flex()
                .items_center()
                .justify_center()
                .rounded(px(6.0))
                .border_2()
                .border_color(if i == current { t.ring } else { rgba(0x00000000) })
                .cursor_pointer()
                .on_click(cx.listener(move |e, _: &ClickEvent, _, cx| {
                    e.model.set_colour(i);
                    cx.notify();
                }))
                .tooltip(tip(format!("Colour {}", i + 1), format!("{}", i + 1)))
                .child(div().size(px(20.0)).rounded(px(4.0)).bg(rgb(c)))
        }));
        let busy = self.busy();
        let can_undo = self.model.can_undo();
        let toolbar = div()
            .h(px(TOOLBAR))
            .flex_none()
            .px(px(12.0))
            .flex()
            .items_center()
            .border_b_1()
            .border_color(t.ink(t.hl))
            .child(div().flex().gap(px(16.0)).child(tool_tab("Pen", Tool::Pen, cx)).child(tool_tab("Highlighter", Tool::Highlighter, cx)))
            .child(div().w(px(12.0)))
            .child(swatches)
            .child(sans(12.0, W4, if warn { t.warnt } else { t.ink(t.t3) }).flex_1().min_w_0().px(px(12.0)).truncate().text_center().child(caption))
            .child(text_btn(
                "shot-undo",
                "Undo",
                "",
                28.0,
                can_undo.then(|| -> Box<dyn Fn(&ClickEvent, &mut Window, &mut App)> {
                    Box::new(cx.listener(|e, _: &ClickEvent, _, cx| {
                        e.model.undo();
                        cx.notify();
                    }))
                }),
                cx,
            )
            .tooltip(if can_undo { tip("Undo", "Ctrl Z · redo Ctrl Shift Z") } else { tip("Nothing to undo", "") }))
            .child(text_btn(
                "shot-save",
                "Save",
                "Ctrl S",
                28.0,
                (!busy).then(|| -> Box<dyn Fn(&ClickEvent, &mut Window, &mut App)> { Box::new(cx.listener(|e, _: &ClickEvent, _, cx| e.save(cx))) }),
                cx,
            )
            .tooltip(tip("Save", "Ctrl S · to Pictures/Screenshots")))
            .child(div().w(px(6.0)))
            .child(primary_btn(
                "shot-copy",
                if matches!(&self.model.status, Status::Busy(s) if s == "Copying…") { "Copying…" } else { "Copy" },
                "↵",
                28.0,
                None,
                cx.listener(|e, _: &ClickEvent, w, cx| e.copy(true, w, cx)),
                cx,
            )
            .tooltip(tip("Copy", "Enter · copies and closes")));
        let (cw, ch) = (self.model.shot.0 * self.model.scale, self.model.shot.1 * self.model.scale);
        let strokes = self.model.strokes();
        let scale = self.model.scale;
        let origin = self.origin.clone();
        let marks = canvas(
            move |bounds: Bounds<Pixels>, _, _| origin.set(bounds.origin),
            move |bounds: Bounds<Pixels>, _, window, _| {
                for s in &strokes {
                    let Some(&(x0, y0)) = s.points.first() else { continue };
                    let width = s.width * scale;
                    let mut pb = PathBuilder::stroke(px(width)).with_style(PathStyle::Stroke(StrokeOptions {
                        line_width: width,
                        line_cap: if s.tool == Tool::Pen { LineCap::Round } else { LineCap::Square },
                        line_join: LineJoin::Round,
                        ..Default::default()
                    }));
                    let at = |x: f32, y: f32| point(bounds.origin.x + px(x * scale), bounds.origin.y + px(y * scale));
                    pb.move_to(at(x0, y0));
                    if s.points.len() == 1 {
                        pb.line_to(at(x0 + 0.01, y0)); // one point: a dot
                    }
                    for &(x, y) in &s.points[1..] {
                        pb.line_to(at(x, y));
                    }
                    if let Ok(path) = pb.build() {
                        let colour = rgb(s.colour);
                        window.paint_path(path, alpha(colour, if s.tool == Tool::Pen { 1.0 } else { HIGHLIGHTER_ALPHA }));
                    }
                }
            },
        )
        .absolute()
        .inset_0();
        let canvas_el = div()
            .id("shot-canvas")
            .w(px(cw))
            .h(px(ch))
            .relative()
            .border_1()
            .border_color(t.ink(0.13))
            .cursor_crosshair()
            .child(img(self.preview.clone()).size_full().object_fit(ObjectFit::Fill))
            .child(marks)
            // Nothing draws while a copy or save renders.
            .on_mouse_down(
                MouseButton::Left,
                cx.listener(|e, ev: &MouseDownEvent, w, cx| {
                    w.focus(&e.focus, cx);
                    if !e.busy() {
                        let (x, y) = e.local(ev.position);
                        e.model.begin(x, y);
                        cx.notify();
                    }
                }),
            )
            .on_mouse_move(cx.listener(|e, ev: &MouseMoveEvent, _, cx| {
                if e.model.drawing() {
                    let (x, y) = e.local(ev.position);
                    e.model.extend(x, y);
                    cx.notify();
                }
            }))
            .on_mouse_up(
                MouseButton::Left,
                cx.listener(|e, _: &MouseUpEvent, _, cx| {
                    e.model.end();
                    cx.notify();
                }),
            )
            .on_mouse_up_out(
                MouseButton::Left,
                cx.listener(|e, _: &MouseUpEvent, _, cx| {
                    e.model.end();
                    cx.notify();
                }),
            );
        let _ = ElementId::Name("".into());
        div()
            .key_context("ShotEditor")
            .track_focus(&self.focus)
            .on_key_down(cx.listener(Self::on_key))
            .size_full()
            .flex()
            .flex_col()
            .bg(t.bg)
            .text_color(t.fg)
            .font_family(crate::ui::SANS)
            .line_height(crate::ui::line())
            .border_1()
            .border_color(t.ink(0.14))
            .child(toolbar)
            .child(div().flex_1().min_h_0().p(px(PADDING)).flex().items_center().justify_center().child(canvas_el))
    }
}

/// `--shot-probe <dir>` (tests; tool/it/screenshot.sh): in each editor that opens, runs `<dir>/steps`,
/// separated by `;`: `strokes` (a pen line, then a highlighter that crosses itself, in image pixels),
/// `save`, `copy` (Enter), `escape`, `wait <ms>`.
#[cfg(target_os = "linux")]
pub fn run_probe(dir: PathBuf, window: gpui_kit::AnyWindowHandle, editor: gpui_kit::WeakEntity<ShotEditor>, cx: &mut App) {
    let log = clippy_platform::log;
    cx.spawn(async move |cx| {
        let wait = async |ms: u64| cx.background_executor().timer(Duration::from_millis(ms)).await;
        wait(800).await; // shown and painted
        let focused = window.update(&mut cx.clone(), |_, w, _| w.is_window_active()).unwrap_or(false);
        log(&format!("[shot-probe] editor open, focused={focused}"));
        let steps = std::fs::read_to_string(dir.join("steps")).unwrap_or_default();
        for step in steps.split(';').map(str::trim).filter(|s| !s.is_empty()) {
            let run = |e: &mut ShotEditor, w: &mut Window, cx: &mut Context<ShotEditor>| match step {
                "strokes" => {
                    let scale = e.model.scale;
                    for (tool, points) in [
                        (Tool::Pen, &[(100.0, 100.0), (600.0, 100.0)][..]),
                        (Tool::Highlighter, &[(1000.0, 700.0), (1600.0, 700.0), (1300.0, 400.0), (1300.0, 1000.0)][..]),
                    ] {
                        e.model.tool = tool;
                        e.model.begin(points[0].0 * scale, points[0].1 * scale);
                        points[1..].iter().for_each(|(x, y)| e.model.extend(x * scale, y * scale));
                        e.model.end();
                    }
                    cx.notify();
                }
                "save" => e.save(cx),
                "copy" => e.copy(true, w, cx),
                "escape" => e.finish(w, cx),
                _ => {}
            };
            let mut app = cx.clone();
            if window.update(&mut app, |_, w, cx| editor.update(cx, |e, cx| run(e, w, cx))).is_err() {
                break;
            }
            if let Some(ms) = step.strip_prefix("wait ").and_then(|n| n.parse().ok()) {
                wait(ms).await;
            }
            while editor.read_with(cx, |e, _| e.busy()).unwrap_or(false) {
                wait(50).await;
            }
            let status = editor.read_with(cx, |e, _| match &e.model.status {
                Status::Idle => "idle".to_string(),
                Status::Busy(s) => format!("busy {s}"),
                Status::Copied => "copied Copied".into(),
                Status::Saved(s) => format!("saved {s}"),
                Status::ConfirmDiscard => "confirmDiscard".into(),
                Status::Error(s) => format!("error {s}"),
            });
            log(&format!("[shot-probe] {step}: {}", status.unwrap_or_else(|_| "closed".into())));
        }
    })
    .detach();
}
