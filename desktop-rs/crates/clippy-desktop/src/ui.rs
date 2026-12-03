//! Panel v2's small building blocks. Port of 0.5's `ui/primitives.dart`: key hints, text and
//! primary buttons, icon buttons, popovers, state dots, the toast.

use gpui_kit::component::input::{Input, InputState};
use gpui_kit::prelude::*;
use gpui_kit::{
    AnyElement, AnyView, App, Bounds, BoxShadow, Context, ClickEvent, DefiniteLength, Div, ElementId, Entity, FontWeight, Hsla, ImageSource, Img, ObjectFit, Rgba, Role, ScrollHandle,
    SharedString, Stateful, Svg, Window, canvas, div, fill, img, point, px, size, svg,
};

use std::rc::Rc;

use crate::stops::{self, Press, Ring, Stop};
use crate::theme::{Theme, alpha, black};

pub const SANS: &str = if cfg!(target_os = "linux") { "Ubuntu Sans derivative Clippy" } else { "Ubuntu Sans" };
pub const MONO: &str = if cfg!(target_os = "linux") { "Ubuntu Sans Mono derivative Clippy" } else { "Ubuntu Sans Mono" };

pub fn theme(cx: &App) -> &Theme {
    cx.global::<Theme>()
}

/// CSS `box-shadow: x y blur spread color`.
pub fn shadow(color: impl Into<Hsla>, x: f32, y: f32, blur: f32, spread: f32) -> BoxShadow {
    BoxShadow { color: color.into(), offset: point(px(x), px(y)), blur_radius: px(blur), spread_radius: px(spread), inset: false }
}

/// One of the design's glyphs (design extract §2.7), `filled` for the star as an indicator.
pub fn glyph(name: &str, size: f32, color: impl Into<Hsla>) -> Svg {
    svg().path(format!("glyph/{name}.svg")).size(px(size)).flex_none().text_color(color)
}

pub fn glyph_filled(name: &str, size: f32, color: impl Into<Hsla>) -> Svg {
    svg().path(format!("glyph/{name}-filled.svg")).size(px(size)).flex_none().text_color(color)
}

/// Text in Ubuntu Sans at a size, line height (px) and weight.
pub fn sans(size: f32, weight: FontWeight, color: impl Into<Hsla>) -> Div {
    div().font_family(SANS).text_size(px(size)).font_weight(weight).text_color(color)
}

pub fn mono(size: f32, weight: FontWeight, color: impl Into<Hsla>) -> Div {
    div().font_family(MONO).text_size(px(size)).font_weight(weight).text_color(color)
}

/// The line height of text that doesn't say one, for a window's root: 0.5 has Material's 1.43
/// there (GPUI's own is 1.62).
pub fn line() -> DefiniteLength {
    gpui_kit::relative(1.43)
}

/// A one-line field with no box of its own. The input has a size and a padding that what's around
/// it doesn't reach.
pub fn field(state: &Entity<InputState>, size: f32) -> Input {
    Input::new(state).appearance(false).px_0().text_size(px(size)).w_full()
}

/// An image that fills its box's width or height and keeps its shape. The ratio isn't the image's:
/// the layout makes a box with one at least as tall as that says (taffy 0.15's leaf), which crops a
/// portrait image; this one never does.
pub fn fitted(image: impl Into<ImageSource>) -> Img {
    img(image).size_full().aspect_ratio(1000.0).object_fit(ObjectFit::Contain)
}

/// How round the corners of a fitted `image` (its size) are where they meet those of its box, `w` by
/// `h` and `radius` round: GPUI clips to rectangles. 0 when the image stands clear of them.
pub fn fitted_radius(image: Option<(u32, u32)>, w: f32, h: f32, radius: f32) -> f32 {
    let Some((iw, ih)) = image.filter(|&(iw, ih)| iw > 0 && ih > 0) else { return 0.0 };
    let ratio = iw as f32 / ih as f32;
    let gap = if ratio > w / h { (h - w / ratio) / 2.0 } else { (w - h * ratio) / 2.0 };
    (radius - gap).max(0.0)
}

/// The thin bar at the right of a list that scrolls, over it. Drawn as it's painted, when the list's
/// size is this frame's.
pub fn scroll_thumb(scroll: &ScrollHandle, margin: f32, ink: impl Into<Hsla>) -> AnyElement {
    let (scroll, ink) = (scroll.clone(), ink.into());
    canvas(
        |_, _, _| (),
        move |bounds, _, window, _| {
            let (view, max) = (f32::from(scroll.bounds().size.height), f32::from(scroll.max_offset().y));
            if max <= 0.5 {
                return;
            }
            let track = f32::from(bounds.size.height) - 2.0 * margin;
            let h = (track * view / (view + max)).max(18.0);
            let y = margin + (track - h) * (-f32::from(scroll.offset().y) / max).clamp(0.0, 1.0);
            let at = bounds.origin + point(bounds.size.width - px(6.0), px(y));
            window.paint_quad(fill(Bounds::new(at, size(px(3.0), px(h))), ink).corner_radii(px(1.5)));
        },
    )
    .absolute()
    .inset_0()
    .into_any_element()
}

pub const W4: FontWeight = FontWeight::NORMAL;
pub const W5: FontWeight = FontWeight::MEDIUM;
pub const W6: FontWeight = FontWeight::SEMIBOLD;

/// "Paste ↵": a label, then its key in meta ink.
pub fn key_hint(label: &str, keys: &str, primary: bool, cx: &App) -> impl IntoElement {
    let t = theme(cx);
    div()
        .flex()
        .flex_none()
        .items_baseline()
        .gap(px(6.0))
        .child(sans(12.0, W4, if primary { t.fg } else { t.ink(t.t2) }).child(label.to_string()))
        .when(!keys.is_empty(), |d| d.child(sans(12.0, W4, t.ink(t.t3)).child(keys.to_string())))
}

/// A text button: 28 h, the label then its key; a faint surface on hover.
pub fn text_btn(
    id: impl Into<ElementId>,
    label: &str,
    keys: &str,
    height: f32,
    on_click: Option<Box<dyn Fn(&ClickEvent, &mut Window, &mut App)>>,
    cx: &App,
) -> Stateful<Div> {
    let t = theme(cx);
    let hover = t.ink(0.06);
    let enabled = on_click.is_some();
    let id: ElementId = id.into();
    let on_click: Option<Press> = on_click.map(Rc::from);
    let focused = on_click.clone().and_then(|f| stops::register(Stop { id: id.to_string(), press: Some(f), ..Default::default() }));
    let el = div()
        .id(id)
        .role(Role::Button)
        .aria_label(label.to_string())
        .flex()
        .flex_none()
        .items_center()
        .h(px(height))
        .px(px(10.0))
        .rounded(px(4.0))
        .when(!enabled, |d| d.opacity(0.5))
        .when_some(on_click, |d, f| d.cursor_pointer().hover(move |s| s.bg(hover)).on_click(move |e, w, cx| f(e, w, cx)))
        .child(
            div()
                .flex()
                .items_baseline()
                .gap(px(6.0))
                .child(sans(13.0, W4, t.ink(t.t2)).whitespace_nowrap().child(label.to_string()))
                .when(!keys.is_empty(), |d| d.child(sans(12.0, W4, t.ink(t.t3)).whitespace_nowrap().child(keys.to_string()))),
        );
    stops::ringed(el, focused, Ring::Button(4.0), t)
}

/// The one filled button on a surface; the stage passes its own colours.
pub fn primary_btn(
    id: impl Into<ElementId>,
    label: &str,
    keys: &str,
    height: f32,
    colors: Option<(Rgba, Rgba)>,
    on_click: impl Fn(&ClickEvent, &mut Window, &mut App) + 'static,
    cx: &App,
) -> Stateful<Div> {
    let t = theme(cx);
    let (bg, fg) = colors.unwrap_or((t.pri, t.prifg));
    let id: ElementId = id.into();
    let on_click: Press = Rc::new(on_click);
    let focused = stops::register(Stop { id: id.to_string(), press: Some(on_click.clone()), ..Default::default() });
    let el = div()
        .id(id)
        .role(Role::Button)
        .aria_label(label.to_string())
        .flex()
        .flex_none()
        .items_center()
        .h(px(height))
        .px(px(14.0))
        .rounded(px(4.0))
        .bg(bg)
        .group("primary")
        .cursor_pointer()
        .on_click(move |e, w, cx| on_click(e, w, cx))
        .child(
            div()
                .group_hover("primary", |s| s.opacity(0.88))
                .flex()
                .items_baseline()
                .gap(px(6.0))
                .child(sans(13.0, W5, fg).whitespace_nowrap().child(label.to_string()))
                .when(!keys.is_empty(), |d| d.child(sans(13.0, W4, alpha(fg, 0.6)).child(keys.to_string()))),
        );
    stops::ringed(el, focused, Ring::Button(4.0), t)
}

/// A 32 × 32 icon button: the glyph in t2, ink on hover or when active (filled for the star).
#[allow(clippy::too_many_arguments)]
pub fn icon_btn(
    id: impl Into<ElementId>,
    glyph_name: &str,
    active: bool,
    size: f32,
    height: f32,
    radius: f32,
    glyph_size: f32,
    on_click: impl Fn(&ClickEvent, &mut Window, &mut App) + 'static,
    cx: &App,
) -> Stateful<Div> {
    let t = theme(cx);
    let (hover_bg, fg) = (t.ink(0.08), t.fg);
    let id = id.into();
    let group: SharedString = format!("ib-{id:?}").into();
    let icon = if active { glyph_filled(glyph_name, glyph_size, t.fg) } else { glyph(glyph_name, glyph_size, t.ink(t.t2)) };
    div()
        .id(id)
        .role(Role::Button)
        .group(group.clone())
        .w(px(size))
        .h(px(height))
        .flex()
        .flex_none()
        .items_center()
        .justify_center()
        .rounded(px(radius))
        .cursor_pointer()
        .hover(move |s| s.bg(hover_bg))
        .on_click(on_click)
        .child(icon.group_hover(group, move |s| s.text_color(fg)))
}

/// A control's tooltip: its label, then its key, on the pop surface.
struct KeyTip {
    label: SharedString,
    keys: SharedString,
}

impl Render for KeyTip {
    fn render(&mut self, _: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let t = theme(cx);
        // GPUI puts it at the pointer: the top padding clears the arrow, and the bottom one keeps
        // it off the pointer where it flips above.
        div().pt(px(18.0)).pb(px(6.0)).font_family(SANS).child(
            div()
                .flex()
                .gap(px(8.0))
                .px(px(10.0))
                .py(px(7.0))
                .rounded(px(4.0))
                .bg(t.pop)
                .shadow(vec![shadow(t.ink(0.14), 0.0, 0.0, 0.0, 1.0), shadow(black(0.4), 0.0, 8.0, 24.0, 0.0)])
                .child(sans(12.0, W4, t.fg).whitespace_nowrap().child(self.label.clone()))
                .when(!self.keys.is_empty(), |d| d.child(sans(12.0, W4, t.ink(t.t3)).whitespace_nowrap().child(self.keys.clone()))),
        )
    }
}

/// For `.tooltip(…)`: shown after half a second over the control.
pub fn tip(label: impl Into<SharedString>, keys: impl Into<SharedString>) -> impl Fn(&mut Window, &mut App) -> AnyView + 'static {
    let (label, keys) = (label.into(), keys.into());
    move |_, cx| {
        let (label, keys) = (label.clone(), keys.clone());
        cx.new(|_| KeyTip { label, keys }).into()
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Dot {
    Ok,
    Warn,
    Hollow,
}

/// The 6 px state dot: green, warning, or hollow for "none".
pub fn state_dot(state: Dot, cx: &App) -> Div {
    let t = theme(cx);
    let d = div().size(px(6.0)).flex_none().rounded_full();
    match state {
        Dot::Ok => d.bg(t.ok),
        Dot::Warn => d.bg(t.warn),
        Dot::Hollow => d.border_1().border_color(t.ink(t.t3)),
    }
}

/// A popover surface: menus, palette, tip.
pub fn popover(cx: &App) -> Div {
    let t = theme(cx);
    div()
        // Presses and the wheel stop here: the backdrop behind would close it first.
        .occlude()
        .p(px(4.0))
        .rounded(px(8.0))
        .bg(t.pop)
        .shadow(vec![shadow(t.ink(0.14), 0.0, 0.0, 0.0, 1.0), shadow(black(0.5), 0.0, 12.0, 32.0, 0.0)])
}

/// The toast at the bottom right: a dot in its tone, the text, an optional action.
pub fn toast_view(text: &str, warn: bool, action: Option<AnyElement>, cx: &App) -> impl IntoElement {
    let t = theme(cx);
    div()
        .max_w(px(640.0))
        .h(px(36.0))
        .pl(px(12.0))
        .pr(px(6.0))
        .flex()
        .items_center()
        .rounded(px(4.0))
        .bg(t.pop)
        .shadow(vec![shadow(t.ink(0.14), 0.0, 0.0, 0.0, 1.0), shadow(black(0.4), 0.0, 8.0, 24.0, 0.0)])
        .child(state_dot(if warn { Dot::Warn } else { Dot::Ok }, cx))
        .child(div().w(px(10.0)))
        .child(sans(13.0, W4, if warn { t.warnt } else { t.fg }).truncate().child(text.to_string()))
        .child(match action {
            Some(a) => div().pl(px(10.0)).child(a).into_any_element(),
            None => div().w(px(6.0)).into_any_element(),
        })
}
