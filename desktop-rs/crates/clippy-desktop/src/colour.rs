//! Colour detail's maths (design extract §3.8, S4). Port of 0.5's `ui/colour_math.dart`.

use gpui_kit::Rgba;

use crate::oklch::to_oklch;

fn to8(c: Rgba) -> (u8, u8, u8) {
    let v = |x: f32| (x * 255.0).round().clamp(0.0, 255.0) as u8;
    (v(c.r), v(c.g), v(c.b))
}

fn from8(r: u8, g: u8, b: u8) -> Rgba {
    Rgba { r: r as f32 / 255.0, g: g as f32 / 255.0, b: b as f32 / 255.0, a: 1.0 }
}

pub fn hex_of(c: Rgba) -> String {
    let (r, g, b) = to8(c);
    format!("#{r:02X}{g:02X}{b:02X}")
}

/// v0.4.2's rgbToHsl: whole degrees and percents.
fn hsl(c: Rgba) -> (i32, i32, i32) {
    let (r, g, b) = to8(c);
    let (r, g, b) = (r as f64 / 255.0, g as f64 / 255.0, b as f64 / 255.0);
    let (mx, mn) = (r.max(g).max(b), r.min(g).min(b));
    let (l, d) = ((mx + mn) / 2.0, mx - mn);
    let s = if d == 0.0 { 0.0 } else { d / (1.0 - (2.0 * l - 1.0).abs()) };
    let mut h = 0.0;
    if d != 0.0 {
        h = if mx == r {
            ((g - b) / d).rem_euclid(6.0)
        } else if mx == g {
            (b - r) / d + 2.0
        } else {
            (r - g) / d + 4.0
        };
        h *= 60.0;
        if h < 0.0 {
            h += 360.0;
        }
    }
    (h.round() as i32, (s * 100.0).round() as i32, (l * 100.0).round() as i32)
}

/// v0.4.2's hslToRgb.
fn from_hsl(h: i32, s: i32, l: i32) -> Rgba {
    let (sat, light) = (s as f64 / 100.0, l as f64 / 100.0);
    let ch = (1.0 - (2.0 * light - 1.0).abs()) * sat;
    let x = ch * (1.0 - ((h as f64 / 60.0).rem_euclid(2.0) - 1.0).abs());
    let m = light - ch / 2.0;
    let (r, g, b) = match h {
        ..60 => (ch, x, 0.0),
        60..120 => (x, ch, 0.0),
        120..180 => (0.0, ch, x),
        180..240 => (0.0, x, ch),
        240..300 => (x, 0.0, ch),
        _ => (ch, 0.0, x),
    };
    let v = |c: f64| ((c + m) * 255.0).round().clamp(0.0, 255.0) as u8;
    from8(v(r), v(g), v(b))
}

/// HEX, RGB, HSL and OKLCH in Panel v2's style: `rgb(233 86 120)`, `hsl(346 77% 63%)`,
/// `oklch(66% 0.18 10)`.
pub fn formats(c: Rgba) -> [(&'static str, String); 4] {
    let (r, g, b) = to8(c);
    let (h, s, l) = hsl(c);
    let o = to_oklch(from8(r, g, b));
    [
        ("HEX", hex_of(c)),
        ("RGB", format!("rgb({r} {g} {b})")),
        ("HSL", format!("hsl({h} {s}% {l}%)")),
        ("OKLCH", format!("oklch({}% {:.2} {})", (o.l * 100.0).round(), o.c, o.h.unwrap_or(0.0).round())),
    ]
}

/// v0.4.2's nine lightness steps (12…92) keeping hue and saturation, dark to light; the colour
/// itself takes its nearest step. (colour, is it the colour itself)
pub fn shades(c: Rgba) -> Vec<(Rgba, bool)> {
    const STEPS: [i32; 9] = [12, 22, 32, 42, 52, 62, 72, 82, 92];
    let (h, s, l) = hsl(c);
    let mut nearest = 0;
    for i in 1..STEPS.len() {
        if (STEPS[i] - l).abs() < (STEPS[nearest] - l).abs() {
            nearest = i;
        }
    }
    STEPS.iter().enumerate().map(|(i, &v)| if i == nearest { (c, true) } else { (from_hsl(h, s, v), false) }).collect()
}

fn lum(c: Rgba) -> f64 {
    let (r, g, b) = to8(c);
    let lin = |v: u8| {
        let x = v as f64 / 255.0;
        if x <= 0.04045 { x / 12.92 } else { ((x + 0.055) / 1.055).powf(2.4) }
    };
    0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
}

/// The WCAG ratio, 1–21.
pub fn contrast_ratio(a: Rgba, b: Rgba) -> f64 {
    let (x, y) = (lum(a), lum(b));
    (x.max(y) + 0.05) / (x.min(y) + 0.05)
}

/// Panel v2's words for WCAG's grades.
pub fn contrast_grade(ratio: f64) -> &'static str {
    if ratio >= 7.0 {
        "AAA"
    } else if ratio >= 4.5 {
        "AA"
    } else if ratio >= 3.0 {
        "large only"
    } else {
        "fails"
    }
}

/// A name for Copy as, from the HSL hue; gray under 10% saturation.
pub fn hue_name(c: Rgba) -> &'static str {
    let (h, s, _) = hsl(c);
    if s < 10 {
        return "gray";
    }
    const NAMES: [(i32, &str); 17] = [
        (10, "red"),
        (40, "orange"),
        (50, "amber"),
        (65, "yellow"),
        (90, "lime"),
        (150, "green"),
        (180, "teal"),
        (200, "cyan"),
        (215, "sky"),
        (240, "blue"),
        (260, "indigo"),
        (280, "violet"),
        (300, "purple"),
        (320, "fuchsia"),
        (340, "pink"),
        (355, "rose"),
        (361, "red"),
    ];
    NAMES.iter().find(|(limit, _)| h < *limit).map_or("red", |(_, n)| n)
}

/// Copy as: CSS, Flutter, Tailwind and GTK CSS.
pub fn copy_as(c: Rgba) -> [(&'static str, String); 4] {
    let (hex, name) = (hex_of(c), hue_name(c));
    [
        ("CSS", format!("--{name}: {hex};")),
        ("Flutter", format!("Color(0xFF{})", &hex[1..])),
        ("Tailwind", format!("bg-[{hex}]")),
        ("GTK CSS", format!("@define-color {name} {hex};")),
    ]
}

#[cfg(test)]
mod tests {
    use super::*;
    use gpui_kit::rgb;

    #[test]
    fn formats_match_panel_v2() {
        let f = formats(rgb(0xE95678));
        assert_eq!(f[0].1, "#E95678");
        assert_eq!(f[1].1, "rgb(233 86 120)");
        assert_eq!(f[2].1, "hsl(346 77% 63%)");
        assert!(f[3].1.starts_with("oklch(66% 0.1"), "{}", f[3].1);
    }

    #[test]
    fn shades_keep_the_colour_at_its_step() {
        let s = shades(rgb(0xE95678));
        assert_eq!(s.len(), 9);
        assert_eq!(s.iter().filter(|(_, me)| *me).count(), 1);
        assert!(s[5].1, "l = 63 is nearest 62");
        assert_eq!(hsl(s[0].0).2, 12);
    }

    #[test]
    fn names_and_grades() {
        assert_eq!(hue_name(rgb(0xE95678)), "rose");
        assert_eq!(hue_name(rgb(0x808080)), "gray");
        assert_eq!(hue_name(rgb(0x3B6FD8)), "blue");
        assert_eq!(contrast_grade(contrast_ratio(rgb(0x000000), rgb(0xFFFFFF))), "AAA");
        assert_eq!(copy_as(rgb(0x3B6FD8))[1].1, "Color(0xFF3B6FD8)");
    }
}
