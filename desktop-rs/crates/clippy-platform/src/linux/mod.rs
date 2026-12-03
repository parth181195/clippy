//! Linux (GNOME) implementations: XWayland for the window and the clipboard, D-Bus for the rest.
//! Ports of the Flutter app's `linux/runner` and `lib/shell`.

pub mod bus;
mod clipboard;
mod dirs;
#[cfg(test)]
mod fake_secrets;
mod focus;
mod geometry;
mod owner;
mod paste;
mod safe_storage;
mod secret_service;
mod selection;
mod window;
mod x11;

pub use clipboard::{
    ClipboardWatcher, clipboard_changed, pause_capture, poll_text_every, read_text, start_clipboard_watcher, to_png, write_files, write_image, write_text,
};
pub use dirs::pictures_dir;
pub use focus::{focused_app, modifiers_held, should_force_shifted_paste};
pub use geometry::{PANEL_COLUMN_WIDTH, PANEL_STRIP_HEIGHT};
pub use paste::{paste_files, paste_image, paste_text};
pub use safe_storage::SafeStorage;
pub use window::{foreground_window, hide_panel, is_window_visible, show_panel, style_panel};

/// 0.5's log lines, which `desktop_flutter/tool/it` reads.
pub fn log(line: &str) {
    use std::io::Write as _;
    let _ = writeln!(std::io::stdout(), "[clippy] {line}");
}
