//! Menu pieces shared by the type menu, the right-click menu and the palette (0.5's
//! `panel/menu_parts.dart`), and custom actions (`actions/run_action.dart`, `dash_guard.dart`).

use std::io::Read;
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

use clippy_core::model::{ClipActionDto, ContentType, DateToken};
use gpui_kit::prelude::*;
use gpui_kit::{Div, ElementId, Stateful, div, px};

use crate::theme::Theme;
use crate::ui::{W4, sans};

/// What a menu row does when chosen.
#[derive(Clone, Debug, PartialEq)]
pub enum Act {
    Paste(i64),
    PastePlain(i64),
    PasteShifted(i64),
    CopyOnly(i64),
    Send(i64),
    /// To one of several phones, by its device id.
    SendTo(i64, String),
    Favourite(i64),
    Pin(i64),
    Edit(i64),
    Delete(i64),
    Run(i64, ClipActionDto),
    SetType(ContentType),
    SetDate(DateToken),
    Pair,
    Sheet,
    Screenshot,
    PickColour,
    RetryTransfer(String),
    CancelTransfer(String),
}

/// One row of a clip menu (right-click or Ctrl+K).
#[derive(Clone, Debug)]
pub struct MenuItem {
    pub label: String,
    pub keys: String,
    pub note: Option<String>,
    pub enabled: bool,
    pub act: Act,
}

impl MenuItem {
    pub fn new(label: impl Into<String>, act: Act) -> Self {
        MenuItem { label: label.into(), keys: String::new(), note: None, enabled: true, act }
    }

    pub fn keys(mut self, keys: &str) -> Self {
        self.keys = keys.to_string();
        self
    }

    pub fn note(mut self, note: Option<String>) -> Self {
        self.note = note;
        self
    }

    pub fn enabled(mut self, on: bool) -> Self {
        self.enabled = on;
        self
    }
}

/// Menu row height, separator height (1 + 4 + 4), group head height, popover padding.
pub const ROW_H: f32 = 28.0;
pub const SEP_H: f32 = 9.0;
pub const HEAD_H: f32 = 26.0;
pub const POP_PAD: f32 = 4.0;

/// One menu or palette row (X§3.5): 28 h, 13 px, the label, a note, the keys. Palette and type
/// menu rows outline the selection; context menu rows only shade it.
pub fn menu_row(id: impl Into<ElementId>, label: &str, note: Option<&str>, keys: &str, enabled: bool, selected: bool, outlined: bool, t: &Theme) -> Stateful<Div> {
    let shade = t.ink(t.sf);
    let meta = t.ink(t.t3);
    div()
        .id(id)
        .role(gpui_kit::Role::MenuItem)
        .aria_label(label.to_string())
        .aria_selected(selected)
        .h(px(ROW_H))
        .flex_none()
        .px(px(10.0))
        .flex()
        .items_center()
        .gap(px(10.0))
        .rounded(px(4.0))
        .when(selected, |d| d.bg(shade))
        // Over the row, so it doesn't push the label in.
        .when(selected && outlined, |d| d.relative().child(div().absolute().inset_0().rounded(px(4.0)).border_1().border_color(t.sel)))
        .when(enabled, |d| d.cursor_pointer().hover(move |s| s.bg(shade)))
        .when(!enabled, |d| d.opacity(0.5))
        .child(sans(13.0, W4, if selected { t.fg } else { t.ink(t.t2) }).flex_1().min_w_0().truncate().child(label.to_string()))
        .when_some(note, |d, n| d.child(sans(12.0, W4, meta).flex_none().child(n.to_string())))
        .when(!keys.is_empty(), |d| d.child(sans(12.0, W4, meta).flex_none().child(keys.to_string())))
}

pub fn separator(t: &Theme) -> Div {
    div().h(px(1.0)).mx(px(6.0)).my(px(4.0)).flex_none().bg(t.ink(t.hl))
}

/// A group's head: 26 h, bottom-aligned, 12 px meta.
pub fn group_head(label: &str, t: &Theme) -> Div {
    div()
        .h(px(HEAD_H))
        .flex_none()
        .flex()
        .items_end()
        .px(px(10.0))
        .pb(px(4.0))
        .child(sans(12.0, W4, t.ink(t.t3)).child(label.to_string()))
}

/// Keeps a popover of `size` at `at` inside a panel of `bounds`, 8 from each edge.
pub fn anchored(at: (f32, f32), size: (f32, f32), bounds: (f32, f32)) -> (f32, f32) {
    let clamp = |v: f32, len: f32, max: f32| v.clamp(8.0, (max - len - 8.0).max(8.0));
    (clamp(at.0, size.0, bounds.0), clamp(at.1, size.1, bounds.1))
}

// ── Custom actions ──

/// A clip that starts with "-" would reach the command as an option: the first run asks, a
/// second run of the same action on the same clip within 10 s goes ahead.
#[derive(Default)]
pub struct DashGuard {
    asked: Option<(i64, i64, Instant)>,
}

impl DashGuard {
    pub fn allows(&mut self, clip: i64, action: i64, content: &str) -> bool {
        if !content.trim_start().starts_with('-') {
            return true;
        }
        let now = Instant::now();
        if let Some((c, a, at)) = self.asked
            && c == clip
            && a == action
            && now.duration_since(at) <= Duration::from_secs(10)
        {
            self.asked = None;
            return true;
        }
        self.asked = Some((clip, action, now));
        false
    }
}

pub fn dash_question(label: &str) -> String {
    format!("“{label}” would take this clip as an option. Run it again to go ahead.")
}

/// Runs `command` with `args` (no shell), waiting at most `timeout`. Ok when it exits 0, else
/// why it didn't: stderr's first line, the exit code, or "timed out".
pub fn run_command(command: &str, args: &[String], timeout: Duration) -> Result<(), String> {
    let mut cmd = Command::new(command);
    cmd.env_remove(crate::TEXT_CONTRAST);
    cmd.args(args).stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::piped());
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        const CREATE_NO_WINDOW: u32 = 0x0800_0000;
        cmd.creation_flags(CREATE_NO_WINDOW);
    }
    let mut child = cmd.spawn().map_err(|e| {
        let m = e.to_string();
        if m.is_empty() { format!("could not run {command}") } else { m }
    })?;
    let mut stderr = child.stderr.take();
    let reader = std::thread::spawn(move || {
        let mut buf = Vec::new();
        if let Some(s) = stderr.as_mut() {
            let _ = s.read_to_end(&mut buf);
        }
        String::from_utf8_lossy(&buf).into_owned()
    });
    let start = Instant::now();
    let status = loop {
        match child.try_wait() {
            Ok(Some(s)) => break s,
            Ok(None) if start.elapsed() >= timeout => {
                let _ = child.kill();
                let _ = child.wait();
                return Err("timed out".into());
            }
            Ok(None) => std::thread::sleep(Duration::from_millis(20)),
            Err(e) => return Err(e.to_string()),
        }
    };
    if status.success() {
        return Ok(());
    }
    let err = reader.join().unwrap_or_default();
    let first = err.trim().lines().next().unwrap_or("").trim().to_string();
    Err(if first.is_empty() { format!("exited with code {}", status.code().unwrap_or(-1)) } else { first })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dash_guard_asks_once() {
        let mut g = DashGuard::default();
        assert!(g.allows(1, 1, "hello"));
        assert!(!g.allows(1, 1, "  -rf"));
        assert!(g.allows(1, 1, "  -rf"));
        assert!(!g.allows(1, 1, "-x"), "asks again after going ahead");
        assert!(!g.allows(2, 1, "-x"), "another clip asks");
    }

    #[test]
    fn anchored_stays_inside() {
        assert_eq!(anchored((10.0, 10.0), (240.0, 100.0), (1000.0, 380.0)), (10.0, 10.0));
        assert_eq!(anchored((900.0, 350.0), (240.0, 100.0), (1000.0, 380.0)), (752.0, 272.0));
        assert_eq!(anchored((0.0, 0.0), (240.0, 100.0), (1000.0, 380.0)), (8.0, 8.0));
    }

    #[cfg(not(windows))]
    #[test]
    fn commands_report_failures() {
        let sh = |line: &str, t| run_command("sh", &["-c".into(), line.into()], t);
        let t = Duration::from_secs(5);
        assert_eq!(sh("exit 0", t), Ok(()));
        assert_eq!(sh("exit 3", t), Err("exited with code 3".into()));
        assert_eq!(sh("echo nope >&2; exit 1", t), Err("nope".into()));
        assert!(sh("sleep 5", Duration::from_millis(200)).is_err());
        assert!(run_command("no-such-command-xyz", &[], t).is_err());
    }

    #[cfg(windows)]
    #[test]
    fn commands_report_failures() {
        let t = Duration::from_secs(5);
        assert_eq!(run_command("cmd", &["/c".into(), "exit 0".into()], t), Ok(()));
        assert_eq!(run_command("cmd", &["/c".into(), "exit 3".into()], t), Err("exited with code 3".into()));
        assert_eq!(run_command("cmd", &["/c".into(), "echo nope 1>&2 & exit 1".into()], t), Err("nope".into()));
        assert!(run_command("no-such-command-xyz", &[], t).is_err());
    }
}
