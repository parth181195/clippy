//! OKLCH as CSS Color 4 and Chromium do it: enough for the card band,
//! `color-mix(in oklch, <app> 36%, <card>)`. Port of 0.5's `ui/oklch.dart`.

use gpui_kit::Rgba;

/// A hue is "powerless" below this chroma: the mix then takes the other colour's hue, as
/// Chromium does for near-greys like the card `#0D0D10` (chroma ≈ 0.006).
const ACHROMATIC: f64 = 0.02;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Oklch {
    pub l: f64,
    pub c: f64,
    pub h: Option<f64>,
}

fn lin(v: f64) -> f64 {
    if v <= 0.04045 { v / 12.92 } else { ((v + 0.055) / 1.055).powf(2.4) }
}

fn gam(v: f64) -> f64 {
    if v <= 0.0031308 { 12.92 * v } else { 1.055 * v.powf(1.0 / 2.4) - 0.055 }
}

pub fn to_oklch(c: Rgba) -> Oklch {
    let (r, g, b) = (lin(c.r as f64), lin(c.g as f64), lin(c.b as f64));
    let l = (0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b).cbrt();
    let m = (0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b).cbrt();
    let s = (0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b).cbrt();
    let ll = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s;
    let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s;
    let bb = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s;
    let chroma = (a * a + bb * bb).sqrt();
    let hue = (chroma >= ACHROMATIC).then(|| bb.atan2(a).to_degrees().rem_euclid(360.0));
    Oklch { l: ll, c: chroma, h: hue }
}

/// sRGB for an OKLCH colour, channels clipped to the gamut. A missing hue is 0.
pub fn from_oklch(l: f64, c: f64, h: Option<f64>) -> Rgba {
    let rad = h.unwrap_or(0.0).to_radians();
    let (a, b) = (c * rad.cos(), c * rad.sin());
    let l_ = l + 0.3963377774 * a + 0.2158037573 * b;
    let m_ = l - 0.1055613458 * a - 0.0638541728 * b;
    let s_ = l - 0.0894841775 * a - 1.2914855480 * b;
    let (ll, mm, ss) = (l_ * l_ * l_, m_ * m_ * m_, s_ * s_ * s_);
    let ch = |v: f64| gam(v.clamp(0.0, 1.0)).clamp(0.0, 1.0) as f32;
    Rgba {
        r: ch(4.0767416621 * ll - 3.3077115913 * mm + 0.2309699292 * ss),
        g: ch(-1.2684380046 * ll + 2.6097574011 * mm - 0.3413193965 * ss),
        b: ch(-0.0041960863 * ll - 0.7034186147 * mm + 1.7076147010 * ss),
        a: 1.0,
    }
}

/// CSS `color-mix(in oklch, a <amount_of_a>, b)`: shorter hue arc; a powerless hue takes the
/// other colour's.
pub fn mix_oklch(a: Rgba, b: Rgba, amount_of_a: f64) -> Rgba {
    let (x, y) = (to_oklch(a), to_oklch(b));
    let (t, u) = (amount_of_a, 1.0 - amount_of_a);
    let hue = match (x.h, y.h) {
        (Some(xh), Some(yh)) => {
            let mut d = yh - xh;
            if d > 180.0 {
                d -= 360.0;
            }
            if d < -180.0 {
                d += 360.0;
            }
            Some((xh + d * u).rem_euclid(360.0))
        }
        (xh, yh) => xh.or(yh),
    };
    from_oklch(x.l * t + y.l * u, x.c * t + y.c * u, hue)
}

/// WCAG relative luminance of an sRGB colour (Flutter's `computeLuminance`).
pub fn luminance(c: Rgba) -> f64 {
    0.2126 * lin(c.r as f64) + 0.7152 * lin(c.g as f64) + 0.0722 * lin(c.b as f64)
}

/// WCAG contrast ratio of two opaque colours.
pub fn contrast(a: Rgba, b: Rgba) -> f64 {
    let (la, lb) = (luminance(a), luminance(b));
    (la.max(lb) + 0.05) / (la.min(lb) + 0.05)
}

#[cfg(test)]
mod tests {
    use super::*;
    use gpui_kit::rgb;

    fn hex(c: Rgba) -> String {
        let to = |v: f32| (v * 255.0).round() as u8;
        format!("#{:02X}{:02X}{:02X}", to(c.r), to(c.g), to(c.b))
    }

    #[test]
    fn round_trips() {
        for c in [0xE95678, 0x3B6FD8, 0x5B2A5E] {
            let o = to_oklch(rgb(c));
            assert_eq!(hex(from_oklch(o.l, o.c, o.h)), hex(rgb(c)), "{c:06X}");
        }
        // Near-greys have a powerless hue (as in Chromium and 0.5), so in a mix the app colour's
        // hue wins; converting one back on its own isn't something the panel does.
        for c in [0x0D0D10, 0xECECF1, 0x000000] {
            assert!(to_oklch(rgb(c)).h.is_none(), "{c:06X} is achromatic");
        }
    }

    #[test]
    fn band_mix_matches_chromium() {
        // 0.5's oklch_test.dart checks these against Chromium's color-mix.
        // Chrome blue at 36% over the OLED card keeps the blue hue (the card's is powerless).
        let band = mix_oklch(rgb(0x3B6FD8), rgb(0x0D0D10), 0.36);
        let o = to_oklch(band);
        assert!(o.h.is_some_and(|h| (h - to_oklch(rgb(0x3B6FD8)).h.unwrap()).abs() < 1.0));
        assert!(band.b > band.r, "stays blue: {}", hex(band));
    }

    #[test]
    fn contrast_ratio() {
        assert!((contrast(rgb(0xFFFFFF), rgb(0x000000)) - 21.0).abs() < 0.01);
        assert!((contrast(rgb(0x000000), rgb(0x000000)) - 1.0).abs() < 1e-9);
    }
}
