//! Paste into the app the person came from: the clipboard, then one Ctrl+V (Ctrl+Shift+V for
//! terminals) through the GNOME extension, else whichever tool there is. What's pasted stays on the
//! clipboard. Port of 0.5's `paste_service.dart`.

use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::thread;
use std::time::Duration;

use anyhow::Result;

use super::{bus, clipboard};
use crate::WatchControl;

/// From the write to the chord: focus returns to the app the panel hid in front of. The panel has
/// waited 80 ms already; 0.5's whole wait is 310 ms.
const SETTLE: Duration = Duration::from_millis(230);

fn run(command: &str, args: &[&str]) -> bool {
    let quiet = Command::new(command).args(args).stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null()).status();
    quiet.is_ok_and(|s| s.success())
}

fn press(shift: bool) {
    let wtype: &[&str] = if shift { &["-M", "ctrl", "-M", "shift", "v", "-m", "shift", "-m", "ctrl"] } else { &["-M", "ctrl", "v", "-m", "ctrl"] };
    let ydotool: &[&str] = if shift { &["key", "29:1", "42:1", "47:1", "47:0", "42:0", "29:0"] } else { &["key", "29:1", "47:1", "47:0", "29:0"] };
    let chord = if shift { "ctrl+shift+v" } else { "ctrl+v" };
    let _ = bus::paste_chord(shift) || run("wtype", wtype) || run("xdotool", &["key", "--clearmodifiers", chord]) || run("ydotool", ydotool);
}

/// Pastes `text` into whatever has focus. Blocks for about a third of a second, so call it off the
/// UI thread. Capture never reads Clippy's own writes, so `control` is only Windows'.
pub fn paste_text(text: &str, shift: bool, _control: &WatchControl) -> Result<()> {
    clipboard::write_text(text)?;
    thread::sleep(SETTLE);
    press(shift);
    Ok(())
}

/// Pastes an image (PNG bytes) into whatever has focus.
pub fn paste_image(png: &[u8], shift: bool, _control: &WatchControl) -> Result<()> {
    clipboard::write_image(png)?;
    thread::sleep(SETTLE);
    press(shift);
    Ok(())
}

/// Pastes files into whatever has focus, as Files' Copy then Ctrl+V would.
pub fn paste_files(paths: &[PathBuf], shift: bool) -> Result<()> {
    clipboard::write_files(paths)?;
    thread::sleep(SETTLE);
    press(shift);
    Ok(())
}
