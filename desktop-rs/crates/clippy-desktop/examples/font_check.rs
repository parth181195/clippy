//! Shows Ubuntu Sans / Ubuntu Sans Mono at 400, 500 and 600 from the bundled variable fonts, to
//! check the platform text system takes them and draws each weight.

use std::borrow::Cow;

use gpui_kit::prelude::*;
use gpui_kit::{App, Bounds, FontWeight, Window, WindowBounds, WindowOptions, div, point, px, rgb, size};

const SANS: &[u8] = include_bytes!("../../../assets/fonts/UbuntuSans-Variable.ttf");
const MONO: &[u8] = include_bytes!("../../../assets/fonts/UbuntuSansMono-Variable.ttf");

struct Check;

impl Render for Check {
    fn render(&mut self, _: &mut Window, _: &mut gpui_kit::Context<Self>) -> impl IntoElement {
        let line = |family: &'static str, w: FontWeight, label: &'static str| {
            div().font_family(family).font_weight(w).text_size(px(28.0)).child(format!("{label} {family} — Search 214 clips… 0123456789"))
        };
        div()
            .size_full()
            .bg(rgb(0x000000))
            .text_color(rgb(0xECECF1))
            .p(px(24.0))
            .flex()
            .flex_col()
            .gap(px(8.0))
            .child(line("Ubuntu Sans", FontWeight::NORMAL, "400"))
            .child(line("Ubuntu Sans", FontWeight::MEDIUM, "500"))
            .child(line("Ubuntu Sans", FontWeight::SEMIBOLD, "600"))
            .child(line("Ubuntu Sans Mono", FontWeight::NORMAL, "400"))
            .child(line("Ubuntu Sans Mono", FontWeight::MEDIUM, "500"))
            .child(line("Segoe UI", FontWeight::NORMAL, "ref"))
    }
}

fn main() {
    gpui_kit::application().run(|cx: &mut App| {
        let r = cx.text_system().add_fonts(vec![Cow::Borrowed(SANS), Cow::Borrowed(MONO)]);
        let names = cx.text_system().all_font_names();
        eprintln!("add_fonts: {r:?}");
        eprintln!("Ubuntu Sans loaded: {}", names.iter().any(|n| n == "Ubuntu Sans"));
        eprintln!("Ubuntu Sans Mono loaded: {}", names.iter().any(|n| n == "Ubuntu Sans Mono"));
        let opts = WindowOptions {
            window_bounds: Some(WindowBounds::Windowed(Bounds::new(point(px(100.0), px(100.0)), size(px(1300.0), px(330.0))))),
            ..Default::default()
        };
        cx.open_window(opts, |_, cx| cx.new(|_| Check)).unwrap();
    });
}
