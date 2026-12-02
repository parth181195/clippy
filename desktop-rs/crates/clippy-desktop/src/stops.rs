//! Keyboard stops in Settings (0.5's `_Control` and `Pressable` focus): each control drawn while
//! Settings collects is a stop, in the order it's built. Tab and Shift+Tab go round them; Space
//! and Enter press one; ← and → move a choice; − and + a stepper. The panel itself keeps GPUI's
//! focus, but for text fields, which are stops too.

use std::cell::RefCell;
use std::rc::Rc;

use gpui_kit::component::input::InputState;
use gpui_kit::prelude::*;
use gpui_kit::{App, Bounds, ClickEvent, Div, Entity, Pixels, ScrollHandle, Stateful, Window, canvas, div, point, px};

use crate::theme::Theme;

pub type Press = Rc<dyn Fn(&ClickEvent, &mut Window, &mut App)>;

#[derive(Clone, Default)]
pub struct Stop {
    pub id: String,
    /// Space, Enter.
    pub press: Option<Press>,
    /// ← and → are this stop's, even at an end.
    pub arrows: bool,
    /// − and + too.
    pub signs: bool,
    pub prev: Option<Press>,
    pub next: Option<Press>,
    pub input: Option<Entity<InputState>>,
}

#[derive(Default)]
struct State {
    collecting: bool,
    stops: Vec<Stop>,
    focused: Option<String>,
    /// The ring isn't drawn while a text field has the focus.
    in_field: bool,
    /// The focused stop was just reached: scroll it into view.
    reveal: bool,
    scroll: Option<ScrollHandle>,
}

thread_local! {
    static STATE: RefCell<State> = RefCell::new(State::default());
}

fn with<R>(f: impl FnOnce(&mut State) -> R) -> R {
    STATE.with(|s| f(&mut s.borrow_mut()))
}

/// Starts collecting: the controls built until [`end`] are this frame's stops.
pub fn begin(in_field: bool, scroll: ScrollHandle) {
    with(|s| {
        s.collecting = true;
        s.stops.clear();
        s.in_field = in_field;
        s.scroll = Some(scroll);
    });
}

pub fn end() {
    with(|s| s.collecting = false);
}

/// Adds a stop while Settings collects. Some(has the focus) when it did.
pub fn register(stop: Stop) -> Option<bool> {
    with(|s| {
        if !s.collecting {
            return None;
        }
        let focused = !s.in_field && s.focused.as_deref() == Some(stop.id.as_str());
        s.stops.push(stop);
        Some(focused)
    })
}

pub fn clear() {
    with(|s| s.focused = None);
}

pub fn focus(id: &str) {
    with(|s| s.focused = Some(id.to_string()));
}

pub fn stops() -> Vec<Stop> {
    with(|s| s.stops.clone())
}

/// The focused stop, while it's drawn.
pub fn focused() -> Option<Stop> {
    with(|s| {
        let id = s.focused.as_deref()?;
        s.stops.iter().find(|x| x.id == id).cloned()
    })
}

/// Moves to the stop after `from` (before, going back), round the ends, and returns it.
pub fn advance(from: Option<&str>, back: bool) -> Option<Stop> {
    with(|s| {
        let n = s.stops.len();
        if n == 0 {
            return None;
        }
        let at = from.and_then(|id| s.stops.iter().position(|x| x.id == id));
        let i = next_index(at, n, back);
        let stop = s.stops[i].clone();
        s.focused = Some(stop.id.clone());
        s.reveal = true;
        Some(stop)
    })
}

fn next_index(at: Option<usize>, n: usize, back: bool) -> usize {
    match (at, back) {
        (None, false) => 0,
        (None, true) => n - 1,
        (Some(i), false) => (i + 1) % n,
        (Some(i), true) => (i + n - 1) % n,
    }
}

/// What a key does to a stop, if anything: the thing to run, or None for "taken, nothing to do".
pub fn key_press(stop: &Stop, key: &str) -> Option<Option<Press>> {
    match key {
        "space" | "enter" if stop.press.is_some() => Some(stop.press.clone()),
        "left" if stop.arrows => Some(stop.prev.clone()),
        "right" if stop.arrows => Some(stop.next.clone()),
        "-" if stop.signs => Some(stop.prev.clone()),
        "=" | "+" if stop.signs => Some(stop.next.clone()),
        _ => None,
    }
}

/// How far to scroll so `item` shows in `view`, with a little room.
fn reveal_by(view: (f32, f32), item: (f32, f32)) -> f32 {
    const ROOM: f32 = 12.0;
    if item.0 < view.0 + ROOM {
        view.0 + ROOM - item.0
    } else if item.1 > view.1 - ROOM {
        view.1 - ROOM - item.1
    } else {
        0.0
    }
}

fn reveal(b: Bounds<Pixels>, window: &mut Window) {
    let Some(scroll) = with(|s| if std::mem::take(&mut s.reveal) { s.scroll.clone() } else { None }) else { return };
    let v = scroll.bounds();
    // The header and the section list are outside what scrolls.
    if b.left() < v.left() || b.bottom() < v.top() - scroll.max_offset().y {
        return;
    }
    let by = reveal_by((v.top().into(), v.bottom().into()), (b.top().into(), b.bottom().into()));
    if by != 0.0 {
        let o = scroll.offset();
        let y = (o.y + px(by)).min(px(0.0)).max(-scroll.max_offset().y);
        scroll.set_offset(point(o.x, y));
        window.on_next_frame(|w, _| w.refresh());
    }
}

/// A control's ring: 1 px of `sel` on its edge. A button's: 2 px of `ring`, 2 outside.
#[derive(Clone, Copy, PartialEq)]
pub enum Ring {
    Control(f32),
    Button(f32),
}

fn ring_view(kind: Ring, t: &Theme) -> Div {
    let d = div().absolute();
    let d = match kind {
        Ring::Control(r) => d.inset_0().rounded(px(r)).border_1().border_color(t.sel),
        Ring::Button(r) => {
            d.top(px(-4.0)).bottom(px(-4.0)).left(px(-4.0)).right(px(-4.0)).rounded(px(r + 4.0)).border_2().border_color(t.ring)
        }
    };
    d.child(canvas(|b, window, _| reveal(b, window), |_, _, _, _| {}).absolute().inset_0())
}

/// `el` with its ring while `focused`.
pub fn ringed<E: ParentElement + Styled>(el: E, focused: Option<bool>, kind: Ring, t: &Theme) -> E {
    if focused == Some(true) { el.relative().child(ring_view(kind, t)) } else { el }
}

/// A group of choices moved with the arrows: `prev` and `next` from where it stands.
pub fn choices(el: Stateful<Div>, id: &str, prev: Option<Press>, next: Option<Press>, signs: bool, t: &Theme) -> Stateful<Div> {
    let focused = register(Stop { id: id.into(), arrows: true, signs, prev, next, ..Default::default() });
    let id = id.to_string();
    let el = ringed(el, focused, Ring::Control(4.0), t);
    if focused.is_none() {
        return el;
    }
    // Any press inside takes focus, so the keyboard carries on from the mouse.
    el.on_any_mouse_down(move |_, w, _| {
        focus(&id);
        w.refresh();
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tab_goes_round() {
        assert_eq!(next_index(None, 3, false), 0);
        assert_eq!(next_index(None, 3, true), 2);
        assert_eq!(next_index(Some(2), 3, false), 0);
        assert_eq!(next_index(Some(0), 3, true), 2);
    }

    #[test]
    fn only_what_is_built_while_collecting_is_a_stop() {
        let stop = |id: &str| Stop { id: id.into(), ..Default::default() };
        assert_eq!(register(stop("outside")), None);
        begin(false, ScrollHandle::new());
        register(stop("a"));
        register(stop("b"));
        end();
        assert_eq!(advance(None, false).unwrap().id, "a");
        assert_eq!(advance(Some("a"), false).unwrap().id, "b");
        assert_eq!(focused().unwrap().id, "b");
        begin(false, ScrollHandle::new());
        assert_eq!(register(stop("b")), Some(true));
        assert_eq!(register(stop("c")), Some(false));
        end();
        begin(true, ScrollHandle::new());
        assert_eq!(register(stop("b")), Some(false), "a text field has the focus");
        end();
        clear();
        assert!(focused().is_none());
    }

    #[test]
    fn keys_belong_to_the_control() {
        let p: Press = Rc::new(|_, _, _| {});
        let toggle = Stop { press: Some(p.clone()), ..Default::default() };
        assert!(matches!(key_press(&toggle, "space"), Some(Some(_))));
        assert!(key_press(&toggle, "left").is_none());
        let seg = Stop { arrows: true, next: Some(p), ..Default::default() };
        assert!(matches!(key_press(&seg, "left"), Some(None)), "taken at the end");
        assert!(matches!(key_press(&seg, "right"), Some(Some(_))));
        assert!(key_press(&seg, "enter").is_none());
        assert!(key_press(&seg, "-").is_none());
    }

    #[test]
    fn reveals_only_what_is_cut_off() {
        assert_eq!(reveal_by((100.0, 300.0), (150.0, 180.0)), 0.0);
        assert_eq!(reveal_by((100.0, 300.0), (310.0, 338.0)), -50.0);
        assert_eq!(reveal_by((100.0, 300.0), (80.0, 108.0)), 32.0);
    }
}
