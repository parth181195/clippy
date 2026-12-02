//! Take a screenshot: hide, snip with Windows' overlay while the clipboard's next image is held
//! back from history, open the editor; then copy, save or close. One capture makes at most one
//! clip, none while incognito. Port of 0.5's `shot/screenshot_flow.dart`.

use std::sync::mpsc::channel;
use std::time::Instant;

use gpui_kit::{AnyWindowHandle, Bounds, TitlebarOptions, WindowBounds, WindowKind, WindowOptions, point, size};

use super::*;
use crate::shot::editor_layout;
use crate::shot_view::{ShotEditor, ShotEvent};

/// How long the snip may take before it's given up on.
const SNIP_WITHIN: Duration = Duration::from_secs(120);

impl Panel {
    /// The screenshot hotkey, Ctrl K's "Take screenshot".
    pub fn take_screenshot(&mut self, cx: &mut Context<Self>) {
        // Nothing drops the marks: an open editor comes to the front instead.
        if let Some(h) = self.shot_window {
            let _ = h.update(cx, |_, w, _| w.activate_window());
            return;
        }
        if self.shot_busy {
            return;
        }
        self.shot_busy = true;
        self.hide(false, cx);
        let control = self.control.clone();
        cx.spawn(async move |this, cx| {
            // The panel's fade stays out of the shot.
            cx.background_executor().timer(Duration::from_millis(250)).await;
            let (tx, rx) = channel();
            control.tap_next_image(tx);
            #[cfg(windows)]
            let started = clippy_platform::start_snip().is_ok();
            #[cfg(not(windows))]
            let started = false;
            let mut result: Result<Option<Vec<u8>>, &str> = if started { Ok(None) } else { Err("Couldn’t open the snip overlay") };
            let begun = Instant::now();
            let (mut seen, mut gone_at): (bool, Option<Instant>) = (false, None);
            while matches!(result, Ok(None)) {
                cx.background_executor().timer(Duration::from_millis(100)).await;
                if let Ok(png) = rx.try_recv() {
                    result = Ok(Some(png));
                    break;
                }
                #[cfg(windows)]
                let running = clippy_platform::snip_running();
                #[cfg(not(windows))]
                let running = false;
                if running {
                    seen = true;
                    gone_at = None;
                } else if seen {
                    // The image can land just after the overlay goes; then it was cancelled.
                    let at = *gone_at.get_or_insert_with(Instant::now);
                    if at.elapsed() > Duration::from_millis(1500) {
                        break;
                    }
                }
                if begun.elapsed() > SNIP_WITHIN {
                    break;
                }
            }
            control.stop_tap();
            let _ = this.update(cx, |p, cx| {
                p.shot_busy = false;
                match result {
                    Ok(Some(png)) => p.open_shot_editor(png, cx),
                    Ok(None) => {} // cancelled: nothing to say
                    Err(why) => p.show_toast(why, true, cx),
                }
            });
        })
        .detach();
    }

    fn open_shot_editor(&mut self, png: Vec<u8>, cx: &mut Context<Self>) {
        let Some((w, h)) = clippy_core::db::image_dimensions(&png) else {
            return self.show_toast("Couldn’t open the screenshot", true, cx);
        };
        let display = cx.primary_display().map(|d| d.bounds());
        let monitor = display.map_or((0.0, 0.0, 1920.0, 1080.0), |b| (f32::from(b.origin.x), f32::from(b.origin.y), f32::from(b.size.width), f32::from(b.size.height)));
        let ((x, y, ww, wh), _, scale) = editor_layout((w as f32, h as f32), monitor);
        let options = WindowOptions {
            window_bounds: Some(WindowBounds::Windowed(Bounds::new(point(px(x), px(y)), size(px(ww), px(wh))))),
            titlebar: Some(TitlebarOptions { title: Some("Screenshot".into()), ..Default::default() }),
            kind: WindowKind::Normal,
            focus: true,
            show: true,
            app_id: Some("io.clippy.app".into()),
            ..Default::default()
        };
        let control = self.control.clone();
        let opened = gpui_kit::open_window(options, cx, move |window, cx| cx.new(|cx| ShotEditor::new(png, (w as f32, h as f32), scale, control, window, cx)));
        let Ok((handle, editor)) = opened else { return self.show_toast("Couldn’t open the screenshot", true, cx) };
        self.shot_window = Some(handle);
        cx.subscribe(&editor, |p, _, ev: &ShotEvent, cx| {
            let ShotEvent::Finished(png) = ev;
            p.shot_window = None;
            p.keep_shot(png.clone(), cx);
        })
        .detach();
    }

    /// History records what the capture left: the last copy, else the plain shot; never while
    /// incognito.
    fn keep_shot(&mut self, png: Vec<u8>, cx: &mut Context<Self>) {
        if self.incognito.is_active() {
            return;
        }
        let kept = {
            let db = self.db.lock().unwrap();
            let excluded = db.excluded_apps().unwrap_or_default();
            clippy_core::pipeline::handle(&db, &ClipboardEvent::Image { png }, Some("screenshot"), &excluded, self.settings.history_size)
        };
        if let Ok(Some(clip)) = kept {
            self.refresh(cx);
            self.selected = Some(clip.id);
            cx.notify();
        }
    }

    pub(super) fn shot_open(&self) -> Option<AnyWindowHandle> {
        self.shot_window
    }
}
