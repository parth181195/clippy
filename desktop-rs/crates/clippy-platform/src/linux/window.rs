//! Placing, showing and hiding the panel by its X11 window id. GPUI has no per-window show, hide
//! or move on any system. Port of 0.5's `panel_window.dart` and `screen_channel.cc`.

use std::time::Duration;

use anyhow::Result;
use x11rb::properties::{WmSizeHints, WmSizeHintsSpecification};
use x11rb::protocol::randr::ConnectionExt as _;
use x11rb::protocol::xproto::{
    AtomEnum, ChangeWindowAttributesAux, ClientMessageEvent, ConfigureWindowAux, ConnectionExt as _, EventMask, MapState, PropMode,
    StackMode, UnmapNotifyEvent,
};
use x11rb::wrapper::ConnectionExt as _;

use super::geometry::{Display, Rect, panel_bounds, pick_display};
use super::x11::{X, x};

/// XWayland's monitors now: measured on every show, never cached (the 0.3.1 bug).
fn displays(x: &X) -> Result<Vec<Display>> {
    let monitors = x.conn.randr_get_monitors(x.root, true)?.reply()?.monitors;
    Ok(monitors
        .iter()
        .enumerate()
        .filter(|(_, m)| m.width > 0 && m.height > 0)
        .map(|(id, m)| Display { id, bounds: Rect::new(m.x.into(), m.y.into(), m.width.into(), m.height.into()), primary: m.primary })
        .collect())
}

fn cursor(x: &X) -> Option<(i32, i32)> {
    let p = x.conn.query_pointer(x.root).ok()?.reply().ok()?;
    Some((p.root_x.into(), p.root_y.into()))
}

pub fn is_window_visible(raw: isize) -> bool {
    let Some(x) = x() else { return false };
    let attrs = x.conn.get_window_attributes(raw as u32).ok().and_then(|c| c.reply().ok());
    attrs.is_some_and(|a| a.map_state != MapState::UNMAPPED)
}

/// The X11 window that has focus. Under XWayland, 0 when a Wayland app has it; GNOME gives focus
/// back by itself when the panel hides.
pub fn foreground_window() -> isize {
    let Some(x) = x() else { return 0 };
    let active = x.conn.get_property(false, x.root, x.atoms._NET_ACTIVE_WINDOW, AtomEnum::WINDOW, 0, 1).ok();
    active.and_then(|c| c.reply().ok()).and_then(|r| r.value32().and_then(|mut v| v.next())).unwrap_or(0) as isize
}

/// GPUI made the panel's window as a 1 × 1 override-redirect pop-up and mapped it (it maps every
/// window it makes): off the screen again, then an ordinary window without a frame, so that GNOME
/// gives it focus and takes it away.
pub fn style_panel(raw: isize) {
    style(raw, b"Clippy");
}

/// The screenshot editor's window, made as the panel's is.
pub fn style_editor(raw: isize) {
    style(raw, b"Clippy screenshot");
}

fn style(raw: isize, title: &[u8]) {
    let style = || -> Result<()> {
        let x = x().ok_or_else(|| anyhow::anyhow!("no X server"))?;
        let w = raw as u32;
        x.conn.unmap_window(w)?;
        x.conn.change_window_attributes(w, &ChangeWindowAttributesAux::new().override_redirect(0))?;
        x.conn.change_property32(PropMode::REPLACE, w, x.atoms._NET_WM_WINDOW_TYPE, AtomEnum::ATOM, &[x.atoms._NET_WM_WINDOW_TYPE_NORMAL])?;
        x.conn.change_property32(PropMode::REPLACE, w, x.atoms._MOTIF_WM_HINTS, x.atoms._MOTIF_WM_HINTS, &[2, 0, 0, 0, 0])?;
        x.conn.change_property8(PropMode::REPLACE, w, AtomEnum::WM_NAME, AtomEnum::STRING, title)?;
        x.conn.change_property8(PropMode::REPLACE, w, x.atoms._NET_WM_NAME, x.atoms.UTF8_STRING, title)?;
        x.conn.sync()?;
        Ok(())
    };
    if let Err(e) = style() {
        eprintln!("clippy: {}'s window: {e:#}", String::from_utf8_lossy(title));
    }
}

fn place(x: &X, w: u32, r: Rect) -> Result<()> {
    // Where and how big, as the person asked: GNOME places a window that doesn't say so itself.
    let hints = WmSizeHints {
        position: Some((WmSizeHintsSpecification::UserSpecified, r.x, r.y)),
        size: Some((WmSizeHintsSpecification::UserSpecified, r.w, r.h)),
        min_size: Some((r.w, r.h)),
        max_size: Some((r.w, r.h)),
        ..Default::default()
    };
    hints.set_normal_hints(&x.conn, w)?;
    let aux = ConfigureWindowAux::new().x(r.x).y(r.y).width(r.w as u32).height(r.h as u32).stack_mode(StackMode::ABOVE);
    x.conn.configure_window(w, &aux)?;
    Ok(())
}

/// In front, with focus. The panel is stamped and asks with the X server's time now: with an older
/// one (its last key), GNOME's focus-stealing prevention maps it behind an X11 app typed in since
/// (the owner, 2026-11-12; tool/it/focus.sh).
fn activate(x: &X, w: u32) -> Result<()> {
    let now = x.server_time()?;
    x.conn.change_property32(PropMode::REPLACE, w, x.atoms._NET_WM_USER_TIME, AtomEnum::CARDINAL, &[now])?;
    x.conn.map_window(w)?;
    // Source 2, a pager: what asks is the person's own key or click.
    let ask = ClientMessageEvent::new(32, w, x.atoms._NET_ACTIVE_WINDOW, [2, now, 0, 0, 0]);
    x.conn.send_event(false, x.root, EventMask::SUBSTRUCTURE_REDIRECT | EventMask::SUBSTRUCTURE_NOTIFY, ask)?;
    Ok(())
}

/// Shows the panel docked to `position` on the pointer's monitor, in front and focused. GNOME says
/// which monitor that is, within `shell_timeout`; XWayland's own cursor is stale over Wayland apps.
pub fn show_panel(raw: isize, position: &str, scale: f32, shell_timeout: Duration) {
    let show = || -> Result<()> {
        let x = x().ok_or_else(|| anyhow::anyhow!("no X server"))?;
        let w = raw as u32;
        let all = displays(x)?;
        let shell = super::bus::pointer_monitor(shell_timeout);
        let cursor = if shell.is_none() { cursor(x) } else { None };
        let (display, source) = pick_display(&all, shell, cursor).ok_or_else(|| anyhow::anyhow!("no monitor"))?;
        let r = panel_bounds(position, display.bounds, scale);
        // Placed before it's mapped, so it never flashes on the old monitor; GNOME may move a
        // window as it maps it, so once more after.
        place(x, w, r)?;
        activate(x, w)?;
        place(x, w, r)?;
        x.conn.sync()?;
        super::log(&format!("[reanchor] bounds {}x{}+{}+{} display={} source={source}", r.w, r.h, r.x, r.y, display.id));
        Ok(())
    };
    if let Err(e) = show() {
        eprintln!("clippy: showing the panel: {e:#}");
    }
}

/// The monitor the pointer is on (see [`show_panel`]).
pub fn pointer_display(shell_timeout: Duration) -> Option<Rect> {
    let x = x()?;
    let all = displays(x).ok()?;
    let shell = super::bus::pointer_monitor(shell_timeout);
    let cursor = if shell.is_none() { cursor(x) } else { None };
    Some(pick_display(&all, shell, cursor)?.0.bounds)
}

/// Shows the screenshot editor at `r`, in front and focused.
pub fn show_editor(raw: isize, r: Rect) {
    let show = || -> Result<()> {
        let x = x().ok_or_else(|| anyhow::anyhow!("no X server"))?;
        let w = raw as u32;
        place(x, w, r)?;
        activate(x, w)?;
        place(x, w, r)?;
        x.conn.sync()?;
        super::log(&format!("[shot] editor {}x{}", r.w, r.h));
        Ok(())
    };
    if let Err(e) = show() {
        eprintln!("clippy: showing the editor: {e:#}");
    }
}

/// A shown window of ours, in front with focus.
pub fn activate_window(raw: isize) {
    if let Some(x) = x()
        && let Err(e) = activate(x, raw as u32).and_then(|()| Ok(x.conn.sync()?))
    {
        eprintln!("clippy: {e:#}");
    }
}

/// Hides the panel; GNOME gives focus back to the app underneath, so `restore_to` is only
/// Windows'.
pub fn hide_panel(raw: isize, restore_to: Option<isize>) {
    let _ = restore_to;
    let hide = || -> Result<()> {
        let Some(x) = x() else { return Ok(()) };
        let w = raw as u32;
        x.conn.unmap_window(w)?;
        // ICCCM 4.1.4: to withdraw a window that may be minimised, say so to the root too.
        let gone = UnmapNotifyEvent { response_type: x11rb::protocol::xproto::UNMAP_NOTIFY_EVENT, sequence: 0, event: x.root, window: w, from_configure: false };
        x.conn.send_event(false, x.root, EventMask::SUBSTRUCTURE_REDIRECT | EventMask::SUBSTRUCTURE_NOTIFY, gone)?;
        x.conn.sync()?;
        Ok(())
    };
    if let Err(e) = hide() {
        eprintln!("clippy: hiding the panel: {e:#}");
    }
}
