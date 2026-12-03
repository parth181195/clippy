//! Take a screenshot: hide, snip with Windows' overlay (GNOME's own picker on Linux) while the
//! clipboard's next image is held back from history, open the editor; then copy, save or close. One
//! capture makes at most one clip, none while incognito. Port of 0.5's `shot/screenshot_flow.dart`.

use gpui_kit::{Bounds, WindowBounds, WindowKind, WindowOptions, point, size};

use super::*;
use crate::shot::editor_layout;
use crate::shot_view::{Shot, ShotEditor, ShotEvent};

/// How long the snip may take before it's given up on.
#[cfg(windows)]
const SNIP_WITHIN: Duration = Duration::from_secs(120);

impl Panel {
    /// The screenshot hotkey, Ctrl K's "Take screenshot" (`from_panel`).
    pub fn take_screenshot(&mut self, from_panel: bool, window: &mut Window, cx: &mut Context<Self>) {
        // Nothing drops the marks: an open editor comes to the front instead.
        if self.shot_window.is_some() {
            return self.focus_editor(cx);
        }
        if self.shot_busy {
            return;
        }
        self.shot_busy = true;
        self.capture_screen(from_panel, window, cx);
    }

    pub(super) fn focus_editor(&mut self, cx: &mut Context<Self>) {
        if let Some(h) = self.shot_window {
            #[cfg(windows)]
            let _ = h.update(cx, |_, w, _| w.activate_window());
            #[cfg(target_os = "linux")]
            let _ = h.update(cx, |_, w, _| clippy_platform::activate_window(crate::hwnd_of(w)));
        }
    }

    #[cfg(windows)]
    fn capture_screen(&mut self, _from_panel: bool, _window: &mut Window, cx: &mut Context<Self>) {
        use std::sync::mpsc::channel;
        use std::time::Instant;
        self.hide(false, cx);
        let control = self.control.clone();
        cx.spawn(async move |this, cx| {
            // The panel's fade stays out of the shot.
            cx.background_executor().timer(Duration::from_millis(250)).await;
            let (tx, rx) = channel();
            control.tap_next_image(tx);
            let started = clippy_platform::start_snip().is_ok();
            let mut result: Result<Option<Vec<u8>>, &str> = if started { Ok(None) } else { Err("Couldn’t open the snip overlay") };
            let begun = Instant::now();
            let (mut seen, mut gone_at): (bool, Option<Instant>) = (false, None);
            while matches!(result, Ok(None)) {
                cx.background_executor().timer(Duration::from_millis(100)).await;
                if let Ok(png) = rx.try_recv() {
                    result = Ok(Some(png));
                    break;
                }
                if clippy_platform::snip_running() {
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

    #[cfg(windows)]
    fn open_shot_editor(&mut self, png: Vec<u8>, cx: &mut Context<Self>) {
        let Some((w, h)) = clippy_core::db::image_dimensions(&png) else {
            return self.show_toast("Couldn’t open the screenshot", true, cx);
        };
        let display = cx.primary_display().map(|d| d.bounds());
        let monitor = display.map_or((0.0, 0.0, 1920.0, 1080.0), |b| (f32::from(b.origin.x), f32::from(b.origin.y), f32::from(b.size.width), f32::from(b.size.height)));
        let ((x, y, ww, wh), _, scale) = editor_layout((w as f32, h as f32), monitor);
        let options = WindowOptions {
            window_bounds: Some(WindowBounds::Windowed(Bounds::new(point(px(x), px(y)), size(px(ww), px(wh))))),
            titlebar: Some(gpui_kit::TitlebarOptions { title: Some("Screenshot".into()), ..Default::default() }),
            kind: WindowKind::Normal,
            focus: true,
            show: true,
            app_id: Some("io.clippy.app".into()),
            ..Default::default()
        };
        let preview = Arc::new(gpui_kit::Image::from_bytes(gpui_kit::ImageFormat::Png, png.clone())).into();
        let shot = Shot { png, size: (w as f32, h as f32), scale, preview, original: None };
        if self.open_editor(shot, options, |_| (), cx).is_none() {
            self.show_toast("Couldn’t open the screenshot", true, cx);
        }
    }

    /// `opened` gets the window's handle as it's made, before it's drawn.
    fn open_editor(
        &mut self,
        shot: Shot,
        options: WindowOptions,
        opened: impl FnOnce(isize) + 'static,
        cx: &mut Context<Self>,
    ) -> Option<(gpui_kit::AnyWindowHandle, gpui_kit::Entity<ShotEditor>)> {
        let control = self.control.clone();
        let (handle, editor) = gpui_kit::open_window(options, cx, move |window, cx| {
            opened(crate::hwnd_of(window));
            cx.new(|cx| ShotEditor::new(shot, control, window, cx))
        })
        .ok()?;
        self.shot_window = Some(handle);
        self.shot_editor = Some(editor.clone());
        cx.subscribe(&editor, |p, _, ev: &ShotEvent, cx| {
            let ShotEvent::Finished { png, copied } = ev;
            p.shot_window = None;
            p.shot_editor = None;
            p.finish_shot(png.clone(), *copied, cx);
        })
        .detach();
        Some((handle, editor))
    }

    /// The snip itself was the clipboard's only image, and it was held back: the plain shot is kept
    /// as a copied one is.
    #[cfg(windows)]
    fn finish_shot(&mut self, png: Vec<u8>, _copied: bool, cx: &mut Context<Self>) {
        self.keep_shot(png, cx);
    }

    /// History records what the capture left: the last copy, else the plain shot; never while
    /// incognito.
    pub(super) fn keep_shot(&mut self, png: Vec<u8>, cx: &mut Context<Self>) {
        if self.incognito.is_active() {
            return;
        }
        let kept = {
            let db = self.db.lock().unwrap();
            let excluded = db.excluded_apps().unwrap_or_default();
            clippy_core::pipeline::handle(&db, &ClipboardEvent::Image { png }, Some("screenshot"), &excluded, self.settings.history_size)
        };
        if let Ok(Some(clip)) = kept {
            self.added(clip.id, clip.content_type, cx);
        }
    }
}

// ── Linux: GNOME's picker, through the desktop portal ──

#[cfg(target_os = "linux")]
mod portal {
    use std::path::PathBuf;

    use clippy_platform::Shot as Taken;
    use gpui_kit::{AsyncWindowContext, RenderImage, WeakEntity};

    use super::*;

    const PORTAL_WITHIN: Duration = Duration::from_secs(5 * 60);

    /// What the editor opens with, read and made ready off the UI thread.
    struct Ready {
        png: Vec<u8>,
        size: (u32, u32),
        /// The window, in GPUI's px.
        window: (f32, f32, f32, f32),
        canvas: (f32, f32),
        scale: f32,
        preview: Arc<RenderImage>,
    }

    /// The shot as the canvas shows it: never bigger than that, and smooth (the GPU's own scaling
    /// skips pixels).
    fn preview(png: &[u8], max: (u32, u32)) -> Option<RenderImage> {
        let mut img = image::load_from_memory(png).ok()?.to_rgba8();
        if img.width() > max.0 || img.height() > max.1 {
            let k = (max.0 as f32 / img.width() as f32).min(max.1 as f32 / img.height() as f32);
            let fit = |v: u32, max: u32| ((v as f32 * k).round() as u32).clamp(1, max);
            img = image::imageops::resize(&img, fit(img.width(), max.0), fit(img.height(), max.1), image::imageops::FilterType::Triangle);
        }
        img.pixels_mut().for_each(|p| p.0.swap(0, 2)); // GPUI's images are BGRA
        Some(RenderImage::new(vec![image::Frame::new(img)]))
    }

    fn ready(png: Vec<u8>, size: (u32, u32), factor: f32) -> Result<Ready, Vec<u8>> {
        let d = clippy_platform::pointer_display(Duration::from_millis(150)).unwrap_or(clippy_platform::Rect::new(0, 0, 1920, 1080));
        let [x, y, w, h] = [d.x, d.y, d.w, d.h].map(|v| v as f32 / factor);
        let (window, canvas, scale) = editor_layout((size.0 as f32, size.1 as f32), (x, y, w, h));
        let max = ((canvas.0 * factor).ceil() as u32, (canvas.1 * factor).ceil() as u32);
        match preview(&png, max) {
            Some(p) => {
                let shown = p.size(0);
                clippy_platform::log(&format!(
                    "[shot] preview {}x{} for a {}x{} canvas at {factor}x",
                    shown.width.0, shown.height.0, canvas.0.round(), canvas.1.round()
                ));
                Ok(Ready { png, size, window, canvas, scale, preview: Arc::new(p) })
            }
            None => Err(png),
        }
    }

    impl Panel {
        pub(super) fn capture_screen(&mut self, from_panel: bool, window: &mut Window, cx: &mut Context<Self>) {
            // Where a failure is said: the panel brought back, else a notification.
            let back = from_panel || self.is_visible();
            let factor = window.scale_factor();
            self.hide(false, cx);
            cx.spawn_in(window, async move |this, cx| {
                // The panel and the menu's fade stay out of the shot.
                cx.background_executor().timer(Duration::from_millis(250)).await;
                clippy_platform::hold_images();
                let taken = cx.background_executor().spawn(async { clippy_platform::take_screenshot(PORTAL_WITHIN) }).await;
                open(&this, taken, from_panel, back, factor, cx).await;
                let _ = this.update(cx, |p, _| p.shot_busy = false);
            })
            .detach();
        }

        fn report_shot(&mut self, why: &'static str, back: bool, window: &mut Window, cx: &mut Context<Self>) {
            if back {
                self.show(window, cx);
                self.show_toast(why, true, cx);
            } else {
                feedback::notify("Screenshot", why.into());
            }
        }

        /// Esc's rule: GNOME's raw shot becomes the clip only if the hold dropped its copy.
        fn keep_plain_shot(&mut self, png: Vec<u8>, cx: &mut Context<Self>) {
            let dropped = cx.background_executor().spawn(async { clippy_platform::shot_copy_dropped() });
            cx.spawn(async move |this, cx| {
                if dropped.await {
                    let _ = this.update(cx, |p, cx| p.keep_shot(png, cx));
                }
            })
            .detach();
        }

        pub(super) fn finish_shot(&mut self, png: Vec<u8>, copied: bool, cx: &mut Context<Self>) {
            if copied { self.keep_shot(png, cx) } else { self.keep_plain_shot(png, cx) }
        }

        fn show_shot(&mut self, r: Ready, original: PathBuf, factor: f32, cx: &mut Context<Self>) -> Result<(), Vec<u8>> {
            let (x, y, w, h) = r.window;
            let options = WindowOptions {
                window_bounds: Some(WindowBounds::Windowed(Bounds::new(point(px(x), px(y)), size(px(w), px(h))))),
                window_decorations: Some(gpui_kit::WindowDecorations::Server), // see main.rs
                titlebar: None,
                kind: WindowKind::PopUp, // see style_panel
                is_resizable: false,
                is_minimizable: false,
                focus: true,
                show: false,
                app_id: Some(crate::profile::CHANNEL.app_id().into()),
                ..Default::default()
            };
            let png = r.png.clone();
            let shot = Shot { png: r.png, size: (r.size.0 as f32, r.size.1 as f32), scale: r.scale, preview: r.preview.into(), original: Some(original) };
            let Some((handle, editor)) = self.open_editor(shot, options, clippy_platform::style_editor, cx) else { return Err(png) };
            let at = clippy_platform::Rect::new((x * factor) as i32, (y * factor) as i32, (w * factor) as i32, (h * factor) as i32);
            let _ = handle.update(cx, |_, w, _| clippy_platform::show_editor(crate::hwnd_of(w), at));
            let _ = r.canvas;
            if let Some(dir) = self.shot_probe.clone() {
                crate::shot_view::run_probe(dir, handle, editor.downgrade(), cx);
            }
            Ok(())
        }
    }

    async fn open(this: &WeakEntity<Panel>, taken: Taken, from_panel: bool, back: bool, factor: f32, cx: &mut AsyncWindowContext) {
        const CANT_OPEN: &str = "Couldn’t open the screenshot";
        let path = match taken {
            Taken::Taken(path) => path,
            Taken::Cancelled => {
                clippy_platform::end_image_hold(None);
                if from_panel {
                    let _ = this.update_in(cx, |p, window, cx| p.show(window, cx));
                }
                return;
            }
            Taken::Failed(why) => {
                clippy_platform::end_image_hold(None);
                let _ = this.update_in(cx, |p, window, cx| p.report_shot(why, back, window, cx));
                return;
            }
        };
        let read = path.clone();
        let png = cx.background_executor().spawn(async move { std::fs::read(read).ok() }).await;
        let size = png.as_deref().and_then(clippy_core::db::image_dimensions);
        clippy_platform::end_image_hold(size);
        let (Some(png), Some(size)) = (png, size) else {
            let _ = this.update_in(cx, |p, window, cx| p.report_shot(CANT_OPEN, back, window, cx));
            return;
        };
        let ready = cx.background_executor().spawn(async move { ready(png, size, factor) }).await;
        let _ = this.update_in(cx, |p, window, cx| {
            // After this point GNOME's copy may be held back already: a failure keeps the plain shot.
            if let Err(png) = ready.and_then(|r| p.show_shot(r, path, factor, cx)) {
                p.keep_plain_shot(png, cx);
                p.report_shot(CANT_OPEN, back, window, cx);
            }
        });
    }

    #[cfg(test)]
    mod tests {
        #[test]
        fn the_preview_fits_its_canvas_and_is_bgra() {
            let img = image::RgbaImage::from_pixel(2560, 1440, image::Rgba([10, 20, 30, 255]));
            let mut png = std::io::Cursor::new(Vec::new());
            img.write_to(&mut png, image::ImageFormat::Png).unwrap();
            let p = super::preview(png.get_ref(), (1176, 662)).unwrap();
            assert_eq!((p.size(0).width.0, p.size(0).height.0), (1176, 662));
            assert_eq!(p.as_bytes(0).unwrap()[..4], [30, 20, 10, 255]);
            let small = super::preview(png.get_ref(), (4000, 4000)).unwrap();
            assert_eq!(small.size(0).width.0, 2560, "never enlarged");
        }
    }
}
