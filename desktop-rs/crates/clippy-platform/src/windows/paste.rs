//! Paste into the app the user came from: put the text on the clipboard, press Ctrl+V (or
//! Ctrl+Shift+V for terminals), then put back what the clipboard held before. Same steps as the
//! Electron adapter, with `SendInput` instead of a PowerShell `SendKeys` process.

use std::thread;
use std::time::Duration;

use anyhow::Result;
use windows::Win32::UI::Input::KeyboardAndMouse::{
    INPUT, INPUT_0, INPUT_KEYBOARD, KEYBD_EVENT_FLAGS, KEYBDINPUT, KEYEVENTF_KEYUP, SendInput, VIRTUAL_KEY,
    VK_CONTROL, VK_SHIFT, VK_V,
};

use super::clipboard::{read_text, write_text};
use crate::WatchControl;

/// Terminal programs that want Ctrl+Shift+V. Windows names of the apps Electron listed, plus
/// Windows' own terminals.
const TERMINAL_APPS: &[&str] = &[
    "windowsterminal", "wt", "wezterm-gui", "wezterm", "alacritty", "kitty", "conemu64", "conemu",
    "cmder", "mintty", "hyper", "tabby", "ghostty", "putty", "openconsole",
];

pub fn should_force_shifted_paste(focused_app: Option<&str>) -> bool {
    let Some(app) = focused_app.map(str::to_lowercase) else { return false };
    TERMINAL_APPS.contains(&app.as_str()) || app.contains("terminal") || app.contains("console")
}

fn key(vk: VIRTUAL_KEY, up: bool) -> INPUT {
    INPUT {
        r#type: INPUT_KEYBOARD,
        Anonymous: INPUT_0 {
            ki: KEYBDINPUT { wVk: vk, dwFlags: if up { KEYEVENTF_KEYUP } else { KEYBD_EVENT_FLAGS(0) }, ..Default::default() },
        },
    }
}

fn send_paste_chord(shift: bool) {
    let mut inputs = vec![key(VK_CONTROL, false)];
    if shift {
        inputs.push(key(VK_SHIFT, false));
    }
    inputs.push(key(VK_V, false));
    inputs.push(key(VK_V, true));
    if shift {
        inputs.push(key(VK_SHIFT, true));
    }
    inputs.push(key(VK_CONTROL, true));
    unsafe {
        SendInput(&inputs, std::mem::size_of::<INPUT>() as i32);
    }
}

/// Pastes `text` into whatever has focus. Blocks for about half a second, so call it off the UI
/// thread. `control` lets the clipboard watcher skip the temporary writes.
pub fn paste_text(text: &str, shift: bool, control: &WatchControl) -> Result<()> {
    // Give focus a beat to return to the app the panel hid in front of.
    thread::sleep(Duration::from_millis(200));
    let saved = read_text();
    if saved.as_deref() != Some(text) {
        write_text(text)?;
    }
    send_paste_chord(shift);
    // Restore after the target app has read the new content.
    thread::sleep(Duration::from_millis(300));
    if let Some(saved) = saved.filter(|s| s != text) {
        control.ignore_text(&saved);
        let _ = write_text(&saved);
    }
    Ok(())
}

/// Pastes an image (PNG bytes) into whatever has focus; it stays on the clipboard. Clippy's own
/// write, so the watcher skips it. Blocks briefly: call it off the UI thread.
pub fn paste_image(png: &[u8], shift: bool, control: &WatchControl) -> Result<()> {
    thread::sleep(Duration::from_millis(200));
    control.ignore_image(png);
    super::clipboard::write_image(png)?;
    send_paste_chord(shift);
    Ok(())
}

/// Pastes files into whatever has focus, as Explorer's Copy then Ctrl+V would.
pub fn paste_files(paths: &[std::path::PathBuf], shift: bool) -> Result<()> {
    thread::sleep(Duration::from_millis(200));
    super::clipboard::write_files(paths)?;
    send_paste_chord(shift);
    Ok(())
}
