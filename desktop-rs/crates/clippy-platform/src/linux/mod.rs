//! Linux (GNOME) implementations: XWayland for the window and the clipboard, D-Bus for the rest.
//! Ports of the Flutter app's `linux/runner` and `lib/shell`.

pub mod bus;
mod clipboard;
mod desktop;
mod dirs;
pub mod extension;
#[cfg(test)]
mod fake_secrets;
mod focus;
mod geometry;
mod owner;
mod paste;
mod portal;
mod safe_storage;
mod secret_service;
mod selection;
pub mod shortcuts;
mod window;
mod x11;

pub use clipboard::{
    ClipboardWatcher, clipboard_changed, end_image_hold, hold_images, pause_capture, poll_text_every, read_text, shot_copy_dropped, start_clipboard_watcher,
    to_png, write_files, write_image, write_text,
};
pub use desktop::{alert, install_autostart, notify, password_apps, play_copy_sound, uninstall_autostart};
pub use dirs::pictures_dir;
pub use focus::{focused_app, modifiers_held, should_force_shifted_paste};
pub use geometry::{PANEL_COLUMN_WIDTH, PANEL_STRIP_HEIGHT, Rect};
pub use paste::{paste_files, paste_image, paste_text};
pub use portal::{Shot, pick_colour, take_screenshot};
pub use safe_storage::SafeStorage;
pub use window::{activate_window, foreground_window, hide_panel, is_window_visible, pointer_display, show_editor, show_panel, style_editor, style_panel};

/// 0.5's log lines, which `desktop_flutter/tool/it` reads.
pub fn log(line: &str) {
    use std::io::Write as _;
    let _ = writeln!(std::io::stdout(), "[clippy] {line}");
}
