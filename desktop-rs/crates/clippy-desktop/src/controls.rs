//! Settings' controls (0.5's `settings/controls.dart` and the layout parts of `settings_view.dart`):
//! none are drawn in the designs, so they're v2 primitives, 28 high with a 4 px radius.

use gpui_kit::prelude::*;
use gpui_kit::{AnyElement, App, ClickEvent, Div, ElementId, Entity, Role, Stateful, Window, div, px, rgba};
use gpui_kit::component::input::{Input, InputState};

use std::rc::Rc;

use crate::stops::{self, Press, Ring, Stop};
use crate::theme::Theme;
use crate::ui::{MONO, SANS, W4, W5, sans, tip};

pub type OnClick = Box<dyn Fn(&ClickEvent, &mut Window, &mut App) + 'static>;

/// History size's steps: v0.4.2's choices, so a saved size is one of them.
pub const HISTORY_STEPS: [i64; 8] = [50, 100, 250, 500, 1000, 2500, 5000, 10000];

/// 10000 → "10 000".
pub fn group_digits(n: i64) -> String {
    let s = n.abs().to_string();
    let mut out = String::new();
    for (i, ch) in s.chars().enumerate() {
        if i > 0 && (s.len() - i) % 3 == 0 {
            out.push(' ');
        }
        out.push(ch);
    }
    if n < 0 { format!("-{out}") } else { out }
}

/// A group of label–control rows: a 12 px title over 32 h rows. As wide as asked, or as the
/// panel allows.
pub fn group(title: &str, width: f32, rows: Vec<AnyElement>, t: &Theme) -> Div {
    div()
        .w(px(width))
        .max_w_full()
        .flex()
        .flex_col()
        .child(div().h(px(22.0)).child(sans(12.0, W4, t.ink(t.t3)).child(title.to_string())))
        .children(rows)
}

/// Groups side by side, wrapping when the panel is narrow.
pub fn groups(items: Vec<Div>) -> Div {
    div().flex().flex_wrap().items_start().gap_x(px(40.0)).gap_y(px(16.0)).children(items)
}

/// A label and its control; a note or a warning under it.
pub fn row(label: &str, control: impl IntoElement, note: Option<&str>, warn: bool, t: &Theme) -> AnyElement {
    div()
        .flex()
        .flex_col()
        .child(
            div()
                .h(px(32.0))
                .flex()
                .items_center()
                .gap(px(12.0))
                .child(sans(13.0, W4, t.ink(t.t2)).flex_1().min_w(px(120.0)).truncate().child(label.to_string()))
                .child(div().flex_none().flex().items_center().child(control)),
        )
        .when_some(note, |d, n| d.child(sans(12.0, W4, if warn { t.warnt } else { t.ink(t.t3) }).pb(px(4.0)).child(n.to_string())))
        .into_any_element()
}

/// On or off: a 28 × 16 track, `ink(.16)` off and `pri` on, a 12 px knob.
pub fn toggle(id: impl Into<ElementId>, value: bool, enabled: bool, on_click: OnClick, t: &Theme) -> Stateful<Div> {
    let id: ElementId = id.into();
    let name = id.to_string();
    let on_click: Press = Rc::from(on_click);
    let focused = enabled.then(|| stops::register(Stop { id: name.clone(), press: Some(on_click.clone()), ..Default::default() })).flatten();
    let el = div()
        .id(id)
        .role(Role::Switch)
        .aria_toggled(value.into())
        .p(px(2.0))
        .when(!enabled, |d| d.opacity(0.4))
        .when(enabled, |d| {
            d.cursor_pointer().on_click(move |e, w, cx| {
                if focused.is_some() {
                    stops::focus(&name);
                }
                on_click(e, w, cx)
            })
        })
        .child(
            div()
                .w(px(28.0))
                .h(px(16.0))
                .p(px(2.0))
                .rounded(px(8.0))
                .bg(if value { t.pri } else { t.ink(0.16) })
                .flex()
                .when(value, |d| d.justify_end())
                .child(div().size(px(12.0)).rounded_full().bg(if value { t.prifg } else { t.fg })),
        );
    stops::ringed(el, focused, Ring::Control(10.0), t)
}

/// The choices before and after the one that's on.
pub fn around(options: &[(bool, Press)]) -> (Option<Press>, Option<Press>) {
    match options.iter().position(|o| o.0) {
        Some(i) => (i.checked_sub(1).map(|p| options[p].1.clone()), options.get(i + 1).map(|o| o.1.clone())),
        None => (None, options.first().map(|o| o.1.clone())),
    }
}

/// One of a few: the header's tabs at 13 px with the 2 px `ring` underline.
pub fn segmented(id: &str, options: Vec<(String, bool, OnClick)>, enabled: bool, t: &Theme) -> Stateful<Div> {
    let options: Vec<(String, bool, Press)> = options.into_iter().map(|(l, on, f)| (l, on, Rc::from(f))).collect();
    let (prev, next) = around(&options.iter().map(|(_, on, f)| (*on, f.clone())).collect::<Vec<_>>());
    let el = div()
        .id(ElementId::Name(id.to_string().into()))
        .h(px(28.0))
        .px(px(4.0))
        .flex()
        .items_center()
        .gap(px(16.0))
        .when(!enabled, |d| d.opacity(0.4))
        .children(options.into_iter().enumerate().map(|(i, (label, on, click))| {
            div()
                .id(ElementId::Name(format!("{id}-{i}").into()))
                .role(Role::RadioButton)
                .aria_label(label.clone())
                .aria_toggled(on.into())
                .h(px(28.0))
                .relative()
                .flex()
                .items_center()
                .when(enabled, |d| d.cursor_pointer().on_click(move |e, w, cx| click(e, w, cx)))
                .child(sans(13.0, if on { W5 } else { W4 }, if on { t.fg } else { t.ink(t.t2) }).whitespace_nowrap().child(label))
                .when(on, |d| d.child(div().absolute().left_0().right_0().bottom_0().h(px(2.0)).bg(t.ring)))
        }));
    if enabled { stops::choices(el, id, prev, next, false, t) } else { el }
}

/// − and + around a tabular number.
pub fn stepper(id: &str, value: i64, lower: Option<OnClick>, higher: Option<OnClick>, t: &Theme) -> Stateful<Div> {
    let (lower, higher): (Option<Press>, Option<Press>) = (lower.map(Rc::from), higher.map(Rc::from));
    let btn = |key: &str, glyph: &str, click: Option<Press>| {
        let enabled = click.is_some();
        div()
            .id(ElementId::Name(format!("{id}-{key}").into()))
            .size(px(28.0))
            .flex()
            .items_center()
            .justify_center()
            .rounded(px(4.0))
            .bg(t.ink(0.06))
            .when_some(click, |d, f| d.cursor_pointer().on_click(move |e, w, cx| f(e, w, cx)))
            .child(sans(15.0, W4, if enabled { t.fg } else { t.ink(t.t3 * 0.6) }).child(glyph.to_string()))
    };
    let el = div()
        .id(ElementId::Name(id.to_string().into()))
        .flex()
        .items_center()
        .child(btn("down", "−", lower.clone()))
        .child(div().w(px(64.0)).flex().justify_center().child(sans(13.0, W4, t.fg).child(group_digits(value))))
        .child(btn("up", "+", higher.clone()));
    stops::choices(el, id, lower, higher, true, t)
}

/// The steps below and above `value`.
pub fn neighbours(value: i64, steps: &[i64]) -> (Option<i64>, Option<i64>) {
    (steps.iter().rev().find(|&&s| s < value).copied(), steps.iter().find(|&&s| s > value).copied())
}

/// A keycap: an `ink(.08)` box with a 12 px label.
pub fn keycap(label: &str, t: &Theme) -> Div {
    div()
        .h(px(22.0))
        .px(px(6.0))
        .flex()
        .items_center()
        .rounded(px(4.0))
        .bg(t.ink(0.08))
        .child(sans(12.0, W5, t.fg).child(label.to_string()))
}

/// A line of text: `ink(.06)` fill, the `sel` outline when focused.
pub fn text_input(state: &Entity<InputState>, width: f32, mono: bool, focused: bool, error: Option<&str>, t: &Theme) -> Div {
    stops::register(Stop { id: format!("input-{}", state.entity_id()), input: Some(state.clone()), ..Default::default() });
    div()
        .flex()
        .items_center()
        .child(
            div()
                .w(px(width))
                .h(px(28.0))
                .px(px(8.0))
                .flex()
                .items_center()
                .rounded(px(4.0))
                .bg(t.ink(0.06))
                .border_1()
                .border_color(if focused { t.sel } else { rgba(0x00000000) })
                .font_family(if mono { MONO } else { SANS })
                .text_size(px(13.0))
                .text_color(t.fg)
                .child(Input::new(state).appearance(false).text_size(px(13.0)).w_full()),
        )
        .when_some(error, |d, e| d.child(div().w(px(10.0))).child(sans(12.0, W4, t.warnt).child(e.to_string())))
}

/// The four layouts as 96 × 36 schematic thumbnails.
pub const LAYOUTS: [(&str, &str); 4] = [("cards", "Cards"), ("mosaic", "Mosaic"), ("sectioned", "Sectioned"), ("spotlight", "Spotlight")];

/// Each layout's shape in a few boxes: (x, y, w, h).
fn thumb_boxes(kind: &str) -> Vec<(f32, f32, f32, f32)> {
    let mut b = Vec::new();
    match kind {
        "cards" => {
            b.push((6.0, 6.0, 22.0, 24.0));
            for i in 0..4 {
                b.push((32.0 + i as f32 * 15.0, 9.0, 12.0, 18.0));
            }
        }
        "mosaic" => {
            b.push((6.0, 6.0, 12.0, 24.0));
            for i in 0..4 {
                b.push((21.0 + i as f32 * 18.0, 6.0, 15.0, 10.5));
                b.push((21.0 + i as f32 * 18.0, 19.5, 15.0, 10.5));
            }
        }
        "sectioned" => {
            for col in 0..4 {
                for row in 0..4 {
                    b.push((6.0 + col as f32 * 22.0, 7.0 + row as f32 * 6.0, 18.0, 3.0));
                }
            }
        }
        _ => {
            for row in 0..4 {
                b.push((6.0, 7.0 + row as f32 * 6.0, 26.0, 3.0));
            }
            b.push((36.0, 6.0, 34.0, 24.0));
            for row in 0..3 {
                b.push((74.0, 7.0 + row as f32 * 6.0, 16.0, 3.0));
            }
        }
    }
    b
}

pub fn layout_thumb(id: &str, label: &str, selected: bool, enabled: bool, on_click: OnClick, t: &Theme) -> Stateful<Div> {
    let ink = t.ink(if selected { 0.5 } else { 0.22 });
    div()
        .id(ElementId::Name(format!("layout-thumb-{id}").into()))
        .role(Role::RadioButton)
        .aria_label(label.to_string())
        .aria_toggled(selected.into())
        .flex()
        .flex_col()
        .items_center()
        .when(!enabled, |d| d.opacity(0.4))
        .when(enabled, |d| d.cursor_pointer().on_click(on_click))
        .child(
            div()
                .w(px(96.0))
                .h(px(36.0))
                .relative()
                .rounded(px(4.0))
                .border(px(if selected { 1.5 } else { 1.0 }))
                .border_color(if selected { t.ring } else { t.ink(0.12) })
                .children(thumb_boxes(id).into_iter().map(move |(x, y, w, h)| {
                    div().absolute().left(px(x)).top(px(y)).w(px(w)).h(px(h)).rounded(px(1.5)).bg(ink)
                })),
        )
        .child(div().h(px(4.0)))
        .child(sans(12.0, if selected { W5 } else { W4 }, if selected { t.fg } else { t.ink(t.t2) }).child(label.to_string()))
}

/// An accent preset: an 18 px swatch, ringed when chosen.
pub fn swatch(name: &str, colour: gpui_kit::Rgba, selected: bool, on_click: OnClick, t: &Theme) -> Stateful<Div> {
    div()
        .id(ElementId::Name(format!("accent-{name}").into()))
        .role(Role::RadioButton)
        .aria_label(name.to_string())
        .aria_toggled(selected.into())
        .size(px(24.0))
        .flex()
        .items_center()
        .justify_center()
        .rounded_full()
        .border(px(1.5))
        .border_color(if selected { t.fg.into() } else { gpui_kit::Hsla::transparent_black() })
        .cursor_pointer()
        .on_click(on_click)
        .tooltip(tip(name.to_string(), ""))
        .child(div().size(px(18.0)).rounded_full().bg(colour))
}

/// An Electron accelerator ("Ctrl+Alt+Shift+V") from what's held, or None when the chord would
/// hijack typing: a key needs a modifier unless it's an F-key, and Shift alone isn't one.
pub fn chord_of(ctrl: bool, alt: bool, shift: bool, win: bool, key: &str) -> Option<String> {
    let f_key = key.len() >= 2 && key.starts_with('F') && key[1..].chars().all(|c| c.is_ascii_digit());
    if !ctrl && !alt && !win && !f_key {
        return None;
    }
    let mut parts: Vec<&str> = Vec::new();
    if ctrl {
        parts.push("Ctrl");
    }
    if alt {
        parts.push("Alt");
    }
    if shift {
        parts.push("Shift");
    }
    if win {
        parts.push("Super");
    }
    parts.push(key);
    Some(parts.join("+"))
}

/// Shown when Shift and a key are pressed: Shift alone isn't a modifier here.
pub const SHIFT_ONLY_HINT: &str = "Add Ctrl, Alt or Super";

/// A GPUI key name as an accelerator key: "a" → "A", "f5" → "F5", "pageup" → "PageUp".
pub fn accelerator_key(key: &str) -> Option<String> {
    let named = match key {
        "space" => "Space",
        "up" => "Up",
        "down" => "Down",
        "left" => "Left",
        "right" => "Right",
        "enter" => "Enter",
        "backspace" => "Backspace",
        "delete" => "Delete",
        "tab" => "Tab",
        "escape" => "Esc",
        "home" => "Home",
        "end" => "End",
        "pageup" => "PageUp",
        "pagedown" => "PageDown",
        "insert" => "Insert",
        _ => "",
    };
    if !named.is_empty() {
        return Some(named.into());
    }
    if key.len() >= 2 && key.starts_with('f') && key[1..].chars().all(|c| c.is_ascii_digit()) {
        return Some(key.to_uppercase());
    }
    let mut chars = key.chars();
    match (chars.next(), chars.next()) {
        (Some(c), None) if c.is_ascii_alphanumeric() => Some(c.to_ascii_uppercase().to_string()),
        (Some(c), None) if !c.is_whitespace() => Some(c.to_string()),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn digits_group_by_three() {
        assert_eq!(group_digits(10000), "10 000");
        assert_eq!(group_digits(250), "250");
        assert_eq!(group_digits(1000), "1 000");
    }

    #[test]
    fn steps_around_a_value() {
        assert_eq!(neighbours(250, &HISTORY_STEPS), (Some(100), Some(500)));
        assert_eq!(neighbours(50, &HISTORY_STEPS), (None, Some(100)));
        assert_eq!(neighbours(300, &HISTORY_STEPS), (Some(250), Some(500)));
    }

    #[test]
    fn chords_need_a_modifier() {
        assert_eq!(chord_of(true, true, false, false, "V").as_deref(), Some("Ctrl+Alt+V"));
        assert_eq!(chord_of(false, false, true, false, "A"), None);
        assert_eq!(chord_of(false, false, false, false, "F9").as_deref(), Some("F9"));
        assert_eq!(accelerator_key("f12").as_deref(), Some("F12"));
        assert_eq!(accelerator_key("a").as_deref(), Some("A"));
        assert_eq!(accelerator_key("pageup").as_deref(), Some("PageUp"));
    }
}
