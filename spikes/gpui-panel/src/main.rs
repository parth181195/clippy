//! Spike: can GPUI do Clippy's bottom panel?
//!
//! What it checks (see README.md for the results table):
//! - borderless, transparent, rounded, always on top, no taskbar entry (`WindowKind::PopUp`)
//! - full-width at the bottom of the monitor the mouse is on, DPI-correct
//! - global hotkey (Ctrl+Alt+V) and tray icon toggle it; Esc or clicking away hides it
//! - focus goes back to the app you were in, and Enter pastes the selected card there
//! - a row of cards in Geist, scrolled with arrow keys / wheel

#![cfg_attr(windows, windows_subsystem = "windows")]

use std::borrow::Cow;
use std::time::Duration;

use gpui_kit::*;

mod platform;

const PANEL_HEIGHT: f32 = 300.0;

actions!(spike, [HidePanel, SelectNext, SelectPrev, PasteSelected]);

struct Clip {
    kind: &'static str,
    text: String,
    age: String,
}

fn fake_clips() -> Vec<Clip> {
    let samples = [
        ("Text", "Meeting moved to 4:30, same room."),
        ("Link", "https://docs.astro.build/en/guides/routing/"),
        ("Code", "fn main() {\n    println!(\"hello from clippy\");\n}"),
        ("Text", "Order #48213 ships tomorrow"),
        ("Color", "#7C5CFF"),
        ("Text", "parth@parth-ubuntu:~$ cargo build --release"),
        ("Link", "https://github.com/zed-industries/zed"),
        ("Code", "SELECT id, title FROM clips WHERE pinned = 1;"),
    ];
    (0..240)
        .map(|i| {
            let (kind, text) = samples[i % samples.len()];
            Clip {
                kind,
                text: text.to_string(),
                age: format!("{}m ago", i * 3 + 1),
            }
        })
        .collect()
}

struct Panel {
    focus: FocusHandle,
    clips: Vec<Clip>,
    selected: usize,
    scroll: ScrollHandle,
}

impl Panel {
    fn new(window: &mut Window, cx: &mut Context<Self>) -> Self {
        let focus = cx.focus_handle();
        focus.focus(window, cx);
        // Clicking another app hides the panel, like Clippy's Electron panel.
        cx.observe_window_activation(window, |_, window, _| {
            if !window.is_window_active() {
                platform::hide_panel(window, false);
            }
        })
        .detach();
        Self {
            focus,
            clips: fake_clips(),
            selected: 0,
            scroll: ScrollHandle::new(),
        }
    }

    fn select(&mut self, index: usize, cx: &mut Context<Self>) {
        self.selected = index.min(self.clips.len().saturating_sub(1));
        self.scroll.scroll_to_item(self.selected);
        cx.notify();
    }

    fn on_hide(&mut self, _: &HidePanel, window: &mut Window, _: &mut Context<Self>) {
        platform::hide_panel(window, true);
    }

    fn on_next(&mut self, _: &SelectNext, _: &mut Window, cx: &mut Context<Self>) {
        self.select(self.selected + 1, cx);
    }

    fn on_prev(&mut self, _: &SelectPrev, _: &mut Window, cx: &mut Context<Self>) {
        self.select(self.selected.saturating_sub(1), cx);
    }

    fn on_paste(&mut self, _: &PasteSelected, window: &mut Window, _: &mut Context<Self>) {
        let text = self.clips[self.selected].text.clone();
        platform::paste_into_previous_app(window, &text);
    }
}

fn kind_color(kind: &str) -> Hsla {
    match kind {
        "Link" => rgb(0x5B9DFF).into(),
        "Code" => rgb(0x46C28E).into(),
        "Color" => rgb(0xE8A23B).into(),
        _ => rgb(0x9A93B8).into(),
    }
}

impl Render for Panel {
    fn render(&mut self, _: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let cards: Vec<_> = self
            .clips
            .iter()
            .enumerate()
            .map(|(i, clip)| {
                let selected = i == self.selected;
                div()
                    .id(("clip", i))
                    .flex_none()
                    .w(px(220.0))
                    .h_full()
                    .p_3()
                    .gap_2()
                    .flex()
                    .flex_col()
                    .rounded(px(12.0))
                    .bg(rgb(0x1C1B22))
                    .border_2()
                    .border_color(if selected { rgb(0x7C5CFF) } else { rgb(0x2A2833) })
                    .hover(|s| s.bg(rgb(0x24232C)))
                    .on_click(cx.listener(move |this, ev: &ClickEvent, window, cx| {
                        this.select(i, cx);
                        if ev.click_count() >= 2 {
                            let text = this.clips[i].text.clone();
                            platform::paste_into_previous_app(window, &text);
                        }
                    }))
                    .child(
                        div()
                            .flex()
                            .justify_between()
                            .text_size(px(11.0))
                            .child(div().text_color(kind_color(clip.kind)).child(clip.kind))
                            .child(div().text_color(rgb(0x6E6880)).child(clip.age.clone())),
                    )
                    .child(
                        div()
                            .flex_1()
                            .overflow_hidden()
                            .text_size(px(13.0))
                            .text_color(rgb(0xECEAF4))
                            .font_family(if clip.kind == "Code" { "Geist Mono" } else { "Geist" })
                            .child(clip.text.clone()),
                    )
            })
            .collect();

        div()
            .key_context("Panel")
            .track_focus(&self.focus)
            .on_action(cx.listener(Self::on_hide))
            .on_action(cx.listener(Self::on_next))
            .on_action(cx.listener(Self::on_prev))
            .on_action(cx.listener(Self::on_paste))
            .size_full()
            .p_2()
            .font_family("Geist")
            .child(
                div()
                    .size_full()
                    .flex()
                    .flex_col()
                    .gap_2()
                    .p_3()
                    .rounded(px(16.0))
                    // Slightly see-through, so the transparent window is visible.
                    .bg(rgba(0x111016E6))
                    .border_1()
                    .border_color(rgb(0x2A2833))
                    .child(
                        div()
                            .flex()
                            .justify_between()
                            .text_size(px(12.0))
                            .text_color(rgb(0x9A93B8))
                            .child("Clippy · GPUI spike")
                            .child(format!(
                                "{} / {}   ←/→ select · Enter paste · Esc hide",
                                self.selected + 1,
                                self.clips.len()
                            )),
                    )
                    .child(
                        div()
                            .id("cards")
                            .flex_1()
                            .flex()
                            .gap_3()
                            .overflow_x_scroll()
                            .track_scroll(&self.scroll)
                            .children(cards),
                    ),
            )
    }
}

fn load_fonts(cx: &App) {
    let fonts: Vec<Cow<'static, [u8]>> = vec![
        Cow::Borrowed(include_bytes!("../../../desktop/assets/fonts/Geist-Regular.woff2")),
        Cow::Borrowed(include_bytes!("../../../desktop/assets/fonts/Geist-Medium.woff2")),
        Cow::Borrowed(include_bytes!("../../../desktop/assets/fonts/GeistMono-Regular.woff2")),
    ];
    if let Err(err) = cx.text_system().add_fonts(fonts) {
        eprintln!("spike: could not load Geist fonts: {err:#}");
    }
}

/// `CLIPPY_SPIKE_BG=transparent|blurred|mica|mica-alt|opaque` picks the window background, to
/// compare how each one looks on this machine. Default: transparent.
fn background_from_env() -> WindowBackgroundAppearance {
    match std::env::var("CLIPPY_SPIKE_BG").as_deref() {
        Ok("blurred") => WindowBackgroundAppearance::Blurred,
        Ok("mica") => WindowBackgroundAppearance::MicaBackdrop,
        Ok("mica-alt") => WindowBackgroundAppearance::MicaAltBackdrop,
        Ok("opaque") => WindowBackgroundAppearance::Opaque,
        _ => WindowBackgroundAppearance::Transparent,
    }
}

fn main() {
    gpui_kit::application().run(|cx: &mut App| {
        gpui_kit::init(cx);
        load_fonts(cx);
        cx.bind_keys([
            KeyBinding::new("escape", HidePanel, Some("Panel")),
            KeyBinding::new("right", SelectNext, Some("Panel")),
            KeyBinding::new("left", SelectPrev, Some("Panel")),
            KeyBinding::new("enter", PasteSelected, Some("Panel")),
        ]);

        let bounds = Bounds::new(point(px(0.0), px(0.0)), size(px(1200.0), px(PANEL_HEIGHT)));
        let options = WindowOptions {
            window_bounds: Some(WindowBounds::Windowed(bounds)),
            titlebar: None,
            kind: WindowKind::PopUp,
            window_background: background_from_env(),
            is_movable: false,
            is_resizable: false,
            is_minimizable: false,
            focus: true,
            // On Windows the hotkey/tray show it; elsewhere show it right away for now.
            show: !cfg!(windows),
            app_id: Some("io.clippy.GpuiSpike".into()),
            ..Default::default()
        };
        // Plain GPUI window, not `gpui_kit::open_window`: that mounts gpui-kit's Root, whose
        // component plugin paints the theme background over the whole window, which hides
        // the transparency. A real app would theme that background transparent instead.
        let handle: AnyWindowHandle = cx
            .open_window(options, |window, cx| cx.new(|cx| Panel::new(window, cx)))
            .expect("open panel window")
            .into();

        platform::install(handle, cx);

        // Poll hotkey/tray events. Both crates deliver through the Win32 message
        // queue that GPUI already pumps on this thread; we only drain their channels.
        cx.spawn(async move |cx| {
            loop {
                cx.background_executor().timer(Duration::from_millis(25)).await;
                let _ = cx.update(|cx| platform::poll_events(handle, cx));
            }
        })
        .detach();
    });
}
