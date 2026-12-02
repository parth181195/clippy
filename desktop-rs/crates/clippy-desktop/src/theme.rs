//! Panel v2's tokens (design extract §2.1). Port of 0.5's `ui/tokens.dart` and
//! `ui/theme_choice.dart`: colours of the chrome; content brings its own.

use clippy_core::settings::Settings;
use gpui_kit::{Global, Hsla, Rgba, rgb, rgba};

use crate::oklch::{contrast, from_oklch, luminance, to_oklch};

#[derive(Clone, Debug, PartialEq)]
pub struct Theme {
    pub bg: Rgba,
    pub card: Rgba,
    /// Popovers, toasts, the sheet.
    pub pop: Rgba,
    /// The ink every text and glyph is drawn in, at an alpha.
    pub fg: Rgba,
    /// Ink alphas: secondary text, meta, hairlines, hover surface, selected surface.
    pub t2: f32,
    pub t3: f32,
    pub hl: f32,
    pub hv: f32,
    pub sf: f32,
    /// 1 px outlines.
    pub sel: Rgba,
    /// The one filled primary button and its text.
    pub pri: Rgba,
    pub prifg: Rgba,
    /// Caret, tab underline, selection and multi rings, order badge.
    pub ring: Rgba,
    /// The inverted stage surface and its text, button and outline.
    pub stage: Rgba,
    pub stagefg: Rgba,
    pub stagebtn: Rgba,
    pub stagebtnfg: Rgba,
    pub stagering: Rgba,
    /// How much of an app's colour goes into its card band.
    pub bm: f64,
    pub ok: Rgba,
    pub warn: Rgba,
    /// Warning text.
    pub warnt: Rgba,
    /// The panel background's opacity (92% when translucent).
    pub opacity: f32,
}

impl Global for Theme {}

impl Theme {
    pub fn oled() -> Theme {
        Theme {
            bg: rgb(0x000000),
            card: rgb(0x0D0D10),
            pop: rgb(0x111114),
            fg: rgb(0xECECF1),
            t2: 0.72,
            t3: 0.55,
            hl: 0.13,
            hv: 0.045,
            sf: 0.08,
            sel: rgba(0xECECF173), // .45
            pri: rgb(0xECECF1),
            prifg: rgb(0x000000),
            ring: rgb(0xECECF1),
            stage: rgb(0xECECF1),
            stagefg: rgb(0x000000),
            stagebtn: rgb(0x000000),
            stagebtnfg: rgb(0xECECF1),
            stagering: rgba(0x00000000),
            bm: 0.36,
            ok: rgb(0x4CB782),
            warn: rgb(0xA55C5C),
            warnt: rgb(0xD99191),
            opacity: 1.0,
        }
    }

    pub fn dark() -> Theme {
        Theme { bg: rgb(0x161618), card: rgb(0x222226), pop: rgb(0x2A2A2E), t3: 0.6, warnt: rgb(0xE09C9C), ..Theme::oled() }
    }

    pub fn light() -> Theme {
        Theme {
            bg: rgb(0xEFEFEB),
            card: rgb(0xFFFFFF),
            pop: rgb(0xFFFFFF),
            fg: rgb(0x1C1C20),
            t2: 0.8,
            t3: 0.64,
            hl: 0.14,
            hv: 0.04,
            sf: 0.06,
            sel: rgba(0x1C1C2080), // .5
            pri: rgb(0x1C1C20),
            prifg: rgb(0xF6F6F3),
            ring: rgb(0x1C1C20),
            stage: rgb(0x1C1C20),
            stagefg: rgb(0xF6F6F3),
            stagebtn: rgb(0xF6F6F3),
            stagebtnfg: rgb(0x1C1C20),
            stagering: rgba(0x00000000),
            bm: 0.18,
            ok: rgb(0x2E8A5A),
            warn: rgb(0xA55C5C),
            warnt: rgb(0x8E3B3B),
            opacity: 1.0,
        }
    }

    /// An accent tints the caret, focus ring, tab underline, selection, the stage's ring and the
    /// one filled button; the stage's Paste takes a darker shade. Too close to the background
    /// (< 3:1), the ring and outlines keep the ink. Text on the fill turns dark when it's light.
    pub fn with_accent(self, accent: Rgba) -> Theme {
        let fill_ink = if luminance(accent) > 0.18 { rgb(0x000000) } else { rgb(0xFFFFFF) };
        let o = to_oklch(accent);
        let shade = from_oklch(0.42, o.c.clamp(0.0, 0.14), o.h);
        let readable = contrast(accent, self.bg) >= 3.0;
        Theme {
            ring: if readable { accent } else { self.fg },
            sel: if readable { accent } else { self.sel },
            stagering: if readable { accent } else { rgba(0x00000000) },
            pri: accent,
            prifg: fill_ink,
            stagebtn: shade,
            stagebtnfg: rgb(0xFFFFFF),
            ..self
        }
    }

    /// The panel's colours for `s`: Auto follows the OS (OLED when dark, Light when light).
    pub fn for_settings(s: &Settings, os_is_light: bool) -> Theme {
        let base = match s.resolved_theme(os_is_light) {
            "dark" => Theme::dark(),
            "light" => Theme::light(),
            _ => Theme::oled(),
        };
        let t = match s.accent_rgb() {
            Some([r, g, b]) => base.with_accent(rgb(((r as u32) << 16) | ((g as u32) << 8) | b as u32)),
            None => base,
        };
        Theme { opacity: s.panel_opacity(os_is_light), ..t }
    }

    /// The ink at `alpha`.
    pub fn ink(&self, alpha: f32) -> Rgba {
        Rgba { a: alpha, ..self.fg }
    }

    /// `ink` blended over `under` (for opaque surfaces like the no-app band).
    pub fn ink_over(&self, alpha: f32, under: Rgba) -> Rgba {
        Rgba {
            r: self.fg.r * alpha + under.r * (1.0 - alpha),
            g: self.fg.g * alpha + under.g * (1.0 - alpha),
            b: self.fg.b * alpha + under.b * (1.0 - alpha),
            a: 1.0,
        }
    }

    pub fn is_light(&self) -> bool {
        luminance(self.bg) > 0.5
    }
}

/// Any colour at `alpha`.
pub fn alpha(c: Rgba, a: f32) -> Rgba {
    Rgba { a, ..c }
}

/// The shadow colours the designs use: black at an alpha.
pub fn black(a: f32) -> Hsla {
    gpui_kit::hsla(0.0, 0.0, 0.0, a)
}

/// Makes `settings`' theme the panel's, and the component library's colours follow it. At start
/// and whenever Settings changes the theme or accent.
pub fn apply(settings: &Settings, cx: &mut gpui_kit::App) {
    let os_is_light = matches!(cx.window_appearance(), gpui_kit::WindowAppearance::Light | gpui_kit::WindowAppearance::VibrantLight);
    let theme = Theme::for_settings(settings, os_is_light);
    {
        // gpui-kit's Root paints the component theme's background over the window: clear, so
        // the panel draws its own. Inputs take v2's caret, ink and placeholder.
        let c = gpui_kit::component::Theme::global_mut(cx);
        c.tokens.background = gpui_kit::transparent_black().into();
        c.tokens.caret = Hsla::from(theme.ring).into();
        c.tokens.foreground = Hsla::from(theme.fg).into();
        c.tokens.muted_foreground = Hsla::from(theme.ink(theme.t3)).into();
        c.tokens.selection = Hsla::from(theme.ink(0.22)).into();
        // Inputs read the component colours, not the tokens: typed text was drawn in the
        // library's default ink, black on the OLED panel.
        c.colors.foreground = theme.fg.into();
        c.colors.muted_foreground = theme.ink(theme.t3).into();
        c.colors.caret = theme.ring.into();
        c.colors.selection = theme.ink(0.22).into();
    }
    cx.set_global(theme);
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn default_settings_give_bone_oled() {
        let t = Theme::for_settings(&Settings::default(), false);
        assert_eq!(t.bg, rgb(0x000000));
        assert_eq!(t.ring, rgb(0xECECF1), "Bone: no accent");
        assert_eq!(t.opacity, 1.0);
    }

    #[test]
    fn accent_tints_ring_and_primary() {
        let mut s = Settings::default();
        s.ui_accent = Some("#7C7CFF".into());
        let t = Theme::for_settings(&s, false);
        assert_eq!(t.ring, rgb(0x7C7CFF));
        assert_eq!(t.pri, rgb(0x7C7CFF));
        assert_eq!(t.stagebtnfg, rgb(0xFFFFFF));
        // A dark accent on OLED is under 3:1: ring stays ink.
        s.ui_accent = Some("#202030".into());
        assert_eq!(Theme::for_settings(&s, false).ring, rgb(0xECECF1));
    }

    #[test]
    fn light_follows_the_os() {
        let t = Theme::for_settings(&Settings::default(), true);
        assert!(t.is_light());
        assert_eq!(t.opacity, 0.92);
    }
}
