//! Clippy's OS edges: Windows, and Linux (GNOME: its extension, D-Bus and XWayland).

use std::collections::HashSet;
use std::sync::{Arc, Mutex};
use std::sync::atomic::{AtomicBool, Ordering};

pub use clippy_core::pipeline::ClipboardEvent;

#[cfg(target_os = "linux")]
mod linux;
#[cfg(windows)]
mod windows;
#[cfg(target_os = "linux")]
pub use linux::*;
#[cfg(windows)]
pub use windows::*;

/// Shared state between the clipboard watcher and the app.
#[derive(Clone, Default)]
pub struct WatchControl {
    /// Settings → skip content password managers mark as sensitive.
    skip_sensitive: Arc<AtomicBool>,
    /// Texts the app is about to write itself (2FA codes): seen once, never emitted.
    ignored: Arc<Mutex<HashSet<String>>>,
    /// Images the app is about to write itself (paste, copy), by sha256: never emitted.
    ignored_images: Arc<Mutex<HashSet<[u8; 32]>>>,
    /// While a screenshot is taken: the next image goes here instead of to history.
    image_tap: Arc<Mutex<Option<std::sync::mpsc::Sender<Vec<u8>>>>>,
}

impl WatchControl {
    pub fn new(skip_sensitive: bool) -> WatchControl {
        let c = WatchControl::default();
        c.set_skip_sensitive(skip_sensitive);
        c
    }

    /// The next clipboard image goes to `tap` (once), not to history: the screenshot it came from
    /// opens in the editor instead.
    pub fn tap_next_image(&self, tap: std::sync::mpsc::Sender<Vec<u8>>) {
        *self.image_tap.lock().unwrap() = Some(tap);
    }

    pub fn stop_tap(&self) {
        *self.image_tap.lock().unwrap() = None;
    }

    pub fn set_skip_sensitive(&self, on: bool) {
        self.skip_sensitive.store(on, Ordering::Relaxed);
    }

    pub fn skip_sensitive(&self) -> bool {
        self.skip_sensitive.load(Ordering::Relaxed)
    }

    /// Treat `text` as already seen: when the clipboard next holds exactly this text it isn't
    /// emitted. Called before writing a 2FA code, so the code never becomes a clip.
    pub fn ignore_text(&self, text: &str) {
        self.ignored.lock().unwrap().insert(text.to_string());
    }

    fn take_ignored(&self, text: &str) -> bool {
        self.ignored.lock().unwrap().remove(text)
    }

    /// Treat this PNG as already seen: Clippy's own image write is never captured. On Linux nothing
    /// Clippy owns is read at all; noting it would swallow the person's own later copy of it.
    pub fn ignore_image(&self, png: &[u8]) {
        use sha2::{Digest, Sha256};
        if cfg!(target_os = "linux") {
            return;
        }
        self.ignored_images.lock().unwrap().insert(Sha256::digest(png).into());
    }

    fn take_ignored_image(&self, hash: &[u8; 32]) -> bool {
        self.ignored_images.lock().unwrap().remove(hash)
    }
}

/// Decides which clipboard changes become events, the way `clipboard-poll.ts` does: a text is
/// emitted when it differs from the last one seen, an image when its bytes differ.
#[derive(Default)]
pub struct ChangeFilter {
    last_text: Option<String>,
    last_image_hash: Option<[u8; 32]>,
}

/// What one clipboard read found.
#[derive(Default, Debug)]
pub struct Snapshot {
    pub text: Option<String>,
    pub png: Option<Vec<u8>>,
    /// A password manager marked the content as sensitive.
    pub sensitive: bool,
}

impl ChangeFilter {
    /// An image that's no event of its own, though a later copy of the same isn't one either.
    #[cfg(target_os = "linux")]
    fn seen_image(&mut self, png: &[u8]) {
        use sha2::{Digest, Sha256};
        self.last_image_hash = Some(Sha256::digest(png).into());
    }

    pub fn events(&mut self, snap: Snapshot, control: &WatchControl) -> Vec<ClipboardEvent> {
        use sha2::{Digest, Sha256};
        if snap.sensitive && control.skip_sensitive() {
            // Remember it as seen so it isn't captured if the setting flips later.
            if let Some(t) = snap.text.filter(|t| !t.is_empty()) {
                self.last_text = Some(t);
            }
            return Vec::new();
        }
        let mut out = Vec::new();
        if let Some(text) = snap.text.filter(|t| !t.is_empty())
            && self.last_text.as_deref() != Some(text.as_str())
        {
            self.last_text = Some(text.clone());
            if !control.take_ignored(&text) {
                out.push(ClipboardEvent::Text { content: text, mime: "text/plain".into() });
            }
        }
        if let Some(png) = snap.png.filter(|p| !p.is_empty()) {
            let hash: [u8; 32] = Sha256::digest(&png).into();
            // A screenshot being taken: its image is the editor's, whatever was seen before.
            if let Some(tap) = control.image_tap.lock().unwrap().take() {
                self.last_image_hash = Some(hash);
                let _ = tap.send(png);
                return out;
            }
            if self.last_image_hash != Some(hash) {
                self.last_image_hash = Some(hash);
                if !control.take_ignored_image(&hash) {
                    out.push(ClipboardEvent::Image { png });
                }
            }
        }
        out
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn snap(text: &str) -> Snapshot {
        Snapshot { text: Some(text.into()), ..Default::default() }
    }

    #[test]
    fn emits_each_new_text_once() {
        let c = WatchControl::new(true);
        let mut f = ChangeFilter::default();
        assert_eq!(f.events(snap("a"), &c).len(), 1);
        assert!(f.events(snap("a"), &c).is_empty());
        assert_eq!(f.events(snap("b"), &c).len(), 1);
    }

    #[test]
    fn ignored_text_is_swallowed_once() {
        let c = WatchControl::new(true);
        let mut f = ChangeFilter::default();
        c.ignore_text("123456");
        assert!(f.events(snap("123456"), &c).is_empty());
        f.events(snap("other"), &c);
        assert_eq!(f.events(snap("123456"), &c).len(), 1);
    }

    #[test]
    fn sensitive_is_skipped_and_remembered() {
        let c = WatchControl::new(true);
        let mut f = ChangeFilter::default();
        let secret = Snapshot { text: Some("pw".into()), sensitive: true, ..Default::default() };
        assert!(f.events(secret, &c).is_empty());
        c.set_skip_sensitive(false);
        assert!(f.events(snap("pw"), &c).is_empty(), "already seen");
    }

    #[test]
    fn images_dedupe_by_bytes() {
        let c = WatchControl::new(true);
        let mut f = ChangeFilter::default();
        let img = || Snapshot { png: Some(vec![9, 9]), ..Default::default() };
        assert_eq!(f.events(img(), &c).len(), 1);
        assert!(f.events(img(), &c).is_empty());
    }
}
