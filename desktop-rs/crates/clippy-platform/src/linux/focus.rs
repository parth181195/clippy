//! The app that has focus, and whether it's a terminal. Port of 0.5's `focused_app.dart` and the
//! terminal list in `paste_service.dart`.

use std::process::Command;
use std::sync::Mutex;

use x11rb::protocol::xproto::{ConnectionExt as _, KeyButMask};

use super::x11::x;

/// What the GNOME extension said last. It reports every focus change, so that stays true until the
/// next one; `xdotool` (XWayland windows only) decides until the first.
static SHELL: Mutex<Option<String>> = Mutex::new(None);

pub fn push_from_shell(app_id: &str) {
    *SHELL.lock().unwrap() = Some(app_id.to_string());
}

pub fn focused_app() -> Option<String> {
    let shell = SHELL.lock().unwrap().clone();
    match shell {
        Some(id) => Some(id).filter(|id| !id.is_empty()),
        None => xdotool(),
    }
}

fn xdotool() -> Option<String> {
    let out = Command::new("timeout").args(["0.2", "xdotool", "getactivewindow", "getwindowname"]).output().ok()?;
    let name = String::from_utf8_lossy(&out.stdout).trim().to_string();
    (out.status.success() && !name.is_empty()).then_some(name)
}

/// Terminal app ids and window names (v0.4.2's TERMINAL_APPS): a paste into one is Ctrl+Shift+V.
const TERMINAL_APPS: &[&str] = &[
    "org.gnome.terminal", "gnome-terminal-server", "gnome-terminal", "org.gnome.console", "kgx", "kitty", "alacritty", "wezterm",
    "org.wezfurlong.wezterm", "terminator", "tilix", "com.gexperts.tilix", "konsole", "org.kde.konsole", "xterm", "urxvt", "foot",
    "org.contourterminal.contour", "com.mitchellh.ghostty", "ghostty",
];

pub fn should_force_shifted_paste(focused_app: Option<&str>) -> bool {
    let Some(app) = focused_app.map(str::to_lowercase) else { return false };
    TERMINAL_APPS.contains(&app.as_str()) || app.contains("terminal") || app.contains("console")
}

/// Alt, Ctrl, Shift and Super, as XWayland sees them now.
pub fn modifiers_held() -> (bool, bool, bool, bool) {
    let mask = x().and_then(|x| x.conn.query_pointer(x.root).ok()?.reply().ok()).map(|p| p.mask).unwrap_or_default();
    let held = |m: KeyButMask| mask.contains(m);
    (held(KeyButMask::MOD1), held(KeyButMask::CONTROL), held(KeyButMask::SHIFT), held(KeyButMask::MOD4))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn terminals_paste_shifted() {
        for app in ["org.gnome.Terminal", "kitty", "com.mitchellh.ghostty", "user@host: ~ — Terminal", "org.gnome.Console"] {
            assert!(should_force_shifted_paste(Some(app)), "{app}");
        }
        for app in [Some("org.gnome.TextEditor"), Some("firefox"), Some(""), None] {
            assert!(!should_force_shifted_paste(app), "{app:?}");
        }
    }
}
