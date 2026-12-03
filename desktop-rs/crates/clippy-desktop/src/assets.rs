//! Assets: Panel v2's 13 glyphs, Lucide icons for anything else, the fonts and images.
//!
//! - `glyph/<name>.svg`, `glyph/star-filled.svg`: the design's glyphs (design extract §2.7) on a
//!   16-unit box, stroke 1.4, round caps and joins, unfilled except the filled star.
//! - `lucide/<name>@<stroke>.svg`, `+fill`: Lucide icons from gpui-kit-assets.

use std::borrow::Cow;

use anyhow::Result;
use gpui_kit::{App, AssetSource, SharedString};

/// The glyph bodies (design extract §2.7, 0.5 `ui/glyphs.dart`).
const GLYPHS: &[(&str, &str)] = &[
    ("search", r#"<circle cx="7" cy="7" r="4.5"/><path d="M10.5 10.5L14 14"/>"#),
    (
        "incog",
        r#"<circle cx="4.8" cy="10.8" r="2.2"/><circle cx="11.2" cy="10.8" r="2.2"/><path d="M7 10.8h2M1.5 7.2h13M4 7.2l1.3-4h5.4l1.3 4"/>"#,
    ),
    // The knobs cut the lines (0.5 fills them with the background); here the lines stop at them.
    (
        "settings",
        r#"<path d="M2 4h1.3M6.7 4H14M2 8h6.8M12.2 8H14M2 12h2.8M8.2 12H14"/><circle cx="5" cy="4" r="1.7"/><circle cx="10.5" cy="8" r="1.7"/><circle cx="6.5" cy="12" r="1.7"/>"#,
    ),
    ("star", r#"<path d="M8 2.2l1.75 3.7 4 .45-3 2.75.85 3.95L8 11.05 4.4 13.05l.85-3.95-3-2.75 4-.45z"/>"#),
    ("pin", r#"<path d="M5.5 2h5M6.6 2v3.8L4.5 9h7L9.4 5.8V2M8 9v5"/>"#),
    ("phone", r#"<rect x="4.5" y="1.5" width="7" height="13" rx="1.5"/><path d="M7 12h2"/>"#),
    ("edit", r#"<path d="M3 13l.8-3L10.5 3.3l2.2 2.2L6 12.2z"/>"#),
    ("trash", r#"<path d="M2.5 4.5h11M6.2 4.5V2.8h3.6v1.7M4 4.5l.7 9h6.6l.7-9"/>"#),
    ("x", r#"<path d="M4 4l8 8M12 4l-8 8"/>"#),
    ("up", r#"<path d="M8 13V3M4 7l4-4 4 4"/>"#),
    ("down", r#"<path d="M8 3v10M4 9l4 4 4-4"/>"#),
    ("file", r#"<path d="M4 1.5h5l3 3v10H4z"/><path d="M9 1.5v3h3"/>"#),
    ("warn", r#"<circle cx="8" cy="8" r="6"/><path d="M8 4.8v3.6M8 10.8v.2"/>"#),
];

/// One file a weight: GPUI's text on Linux draws a variable font at its default weight only
/// (tool/make_linux_fonts.py).
#[cfg(target_os = "linux")]
pub const FONTS: &[&[u8]] = &[
    include_bytes!("../../../assets/fonts/UbuntuSansClippy-Regular.ttf"),
    include_bytes!("../../../assets/fonts/UbuntuSansClippy-Medium.ttf"),
    include_bytes!("../../../assets/fonts/UbuntuSansClippy-SemiBold.ttf"),
    include_bytes!("../../../assets/fonts/UbuntuSansMonoClippy-Regular.ttf"),
    include_bytes!("../../../assets/fonts/UbuntuSansMonoClippy-Medium.ttf"),
    include_bytes!("../../../assets/fonts/UbuntuSansMonoClippy-SemiBold.ttf"),
];

#[cfg(not(target_os = "linux"))]
pub const FONTS: &[&[u8]] = &[
    include_bytes!("../../../assets/fonts/UbuntuSans-Variable.ttf"),
    include_bytes!("../../../assets/fonts/UbuntuSansMono-Variable.ttf"),
];

#[cfg(windows)]
pub const TRAY_PNG: &[u8] = include_bytes!("../../../../desktop/assets/icons/tray.png");

pub struct Assets;

fn glyph_svg(name: &str) -> Option<String> {
    let (name, filled) = match name.strip_suffix("-filled") {
        Some(n) => (n, true),
        None => (name, false),
    };
    let body = GLYPHS.iter().find(|(n, _)| *n == name)?.1;
    // Only the star has a filled form; the rest keep their outline, in the stronger ink.
    let fill = if filled && name == "star" { "currentColor" } else { "none" };
    Some(format!(
        r#"<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" viewBox="0 0 16 16" fill="{fill}" stroke="currentColor" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round">{body}</svg>"#
    ))
}

/// `search@1.8+fill` → ("search", "1.8", fill).
fn parse_icon_path(spec: &str) -> (&str, &str, bool) {
    let (spec, fill) = match spec.strip_suffix("+fill") {
        Some(s) => (s, true),
        None => (spec, false),
    };
    match spec.split_once('@') {
        Some((name, width)) => (name, width, fill),
        None => (spec, "2", fill),
    }
}

impl AssetSource for Assets {
    fn load(&self, path: &str) -> Result<Option<Cow<'static, [u8]>>> {
        if let Some(name) = path.strip_prefix("glyph/").and_then(|p| p.strip_suffix(".svg")) {
            return Ok(glyph_svg(name).map(|s| Cow::Owned(s.into_bytes())));
        }
        if let Some(spec) = path.strip_prefix("lucide/").and_then(|p| p.strip_suffix(".svg")) {
            let (name, width, fill) = parse_icon_path(spec);
            let Some(bytes) = gpui_kit::assets::Assets.load(&format!("icons/{name}.svg"))? else { return Ok(None) };
            let mut svg = String::from_utf8_lossy(&bytes).replacen(r#"stroke-width="2""#, &format!(r#"stroke-width="{width}""#), 1);
            if fill {
                svg = svg.replacen(r#"fill="none""#, r#"fill="currentColor""#, 1);
            }
            return Ok(Some(Cow::Owned(svg.into_bytes())));
        }
        gpui_kit::assets::Assets.load(path)
    }

    fn list(&self, path: &str) -> Result<Vec<SharedString>> {
        gpui_kit::assets::Assets.list(path)
    }
}

/// Registers Ubuntu Sans and Ubuntu Sans Mono and checks the text system resolves them.
pub fn load_fonts(cx: &App) -> Result<()> {
    cx.text_system().add_fonts(FONTS.iter().map(|f| Cow::Borrowed(*f)).collect())?;
    let names = cx.text_system().all_font_names();
    for family in [crate::ui::SANS, crate::ui::MONO] {
        if !names.iter().any(|n| n == family) {
            anyhow::bail!("font family {family} didn't load");
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn glyphs_and_icons_load() {
        for name in ["search", "incog", "settings", "star", "star-filled", "pin", "phone", "edit", "trash", "x", "up", "down", "file", "warn"] {
            assert!(Assets.load(&format!("glyph/{name}.svg")).unwrap().is_some(), "{name}");
        }
        assert!(String::from_utf8_lossy(&Assets.load("glyph/star-filled.svg").unwrap().unwrap()).contains(r#"fill="currentColor""#));
        assert!(Assets.load("glyph/nope.svg").unwrap().is_none());
        let s = Assets.load("lucide/search@1.6.svg").unwrap().unwrap();
        assert!(String::from_utf8_lossy(&s).contains(r#"stroke-width="1.6""#));
        assert_eq!(parse_icon_path("star@1.8+fill"), ("star", "1.8", true));
    }
}
