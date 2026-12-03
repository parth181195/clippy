//! Linux (GNOME) implementations: XWayland for the window and the clipboard, D-Bus for the rest.
//! Ports of the Flutter app's `linux/runner` and `lib/shell`.

pub mod bus;
mod clipboard;
mod dirs;
mod focus;
mod geometry;
mod window;
mod x11;

pub use clipboard::write_image;
pub use dirs::pictures_dir;
pub use focus::{focused_app, modifiers_held, should_force_shifted_paste};
pub use geometry::{PANEL_COLUMN_WIDTH, PANEL_STRIP_HEIGHT};
pub use window::{foreground_window, hide_panel, is_window_visible, show_panel, style_panel};

/// 0.5's log lines, which `desktop_flutter/tool/it` reads.
pub fn log(line: &str) {
    use std::io::Write as _;
    let _ = writeln!(std::io::stdout(), "[clippy] {line}");
}
