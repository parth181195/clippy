//! Windows implementations.

mod app;
mod autostart;
mod clipboard;
mod colour_picker;
mod focus;
mod notify;
mod paste;
mod safe_storage;
mod snip;
pub mod single_instance;
mod sound;
mod win_v;
mod window;

pub use app::{alert, set_app_id};
pub use autostart::{install_autostart, uninstall_autostart};
pub use clipboard::{ClipboardWatcher, read_text, start_clipboard_watcher, to_png, write_files, write_image, write_text};
pub use colour_picker::pick_colour;
pub use focus::{focused_app, modifiers_held};
pub use notify::notify;
pub use paste::{paste_files, paste_image, paste_text, should_force_shifted_paste};
pub use safe_storage::SafeStorage;
pub use snip::{pictures_dir, snip_running, start_snip};
pub use sound::play_copy_sound;
pub use win_v::{WinV, win_v_pressed};
pub use window::{
    PANEL_COLUMN_WIDTH, PANEL_STRIP_HEIGHT, foreground_window, hide_panel, is_window_visible, show_panel, style_panel,
};
