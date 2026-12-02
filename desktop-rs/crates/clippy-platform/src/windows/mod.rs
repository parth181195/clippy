//! Windows implementations.

mod clipboard;
mod focus;
mod paste;
mod sound;

pub use clipboard::{ClipboardWatcher, read_text, start_clipboard_watcher, write_text};
pub use focus::focused_app;
pub use paste::{paste_text, should_force_shifted_paste};
pub use sound::play_copy_sound;
