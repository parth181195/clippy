//! The sound and the notification for a new local capture. Port of 0.5's `CopyFeedback`
//! (`shell/copy_feedback.dart`): phone clips, edits and merges don't come through here.

use clippy_core::model::ContentType;
use clippy_core::secret::looks_secret;

use super::*;

/// v0.4.2's notification titles, with British spelling.
fn capture_title(t: ContentType) -> &'static str {
    match t {
        ContentType::Text => "Text captured",
        ContentType::Link => "Link captured",
        ContentType::Code => "Code captured",
        ContentType::Color => "Colour captured",
        ContentType::Emoji => "Emoji captured",
        ContentType::Image => "Image captured",
        ContentType::File => "File path captured",
    }
}

/// A secret would sit in the system's list: it says Hidden.
fn capture_body(t: ContentType, preview: &str) -> String {
    if matches!(t, ContentType::Text | ContentType::Code) && looks_secret(preview) {
        return "Hidden".into();
    }
    preview.chars().take(140).collect()
}

pub(super) fn notify(title: &'static str, body: String) {
    let shown = std::thread::Builder::new().name("notify".into()).spawn(move || {
        // The icon goes beside the database; Windows reads it from a file.
        #[cfg(windows)]
        let icon = crate::profile::db_path().and_then(|db| {
            let p = db.parent()?.join("notification.png");
            (p.exists() || std::fs::write(&p, crate::assets::TRAY_PNG).is_ok()).then_some(p)
        });
        #[cfg(not(windows))]
        let icon: Option<std::path::PathBuf> = None;
        if let Err(e) = clippy_platform::notify(crate::profile::CHANNEL.app_id(), crate::profile::CHANNEL.name(), icon.as_deref(), title, &body) {
            eprintln!("clippy: notification: {e:#}");
        }
    });
    if let Err(e) = shown {
        eprintln!("clippy: notification: {e}");
    }
}

impl Panel {
    /// Both switches are read each time, so they apply live.
    pub(super) fn captured(&self, t: ContentType, preview: &str) {
        if self.settings.sound_on_copy {
            clippy_platform::play_copy_sound();
        }
        if self.settings.notifications_on_copy {
            notify(capture_title(t), capture_body(t, preview));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_body_is_short_and_keeps_secrets() {
        assert_eq!(capture_title(ContentType::Color), "Colour captured");
        assert_eq!(capture_body(ContentType::Text, "hello"), "hello");
        assert_eq!(capture_body(ContentType::Text, &"é".repeat(200)).chars().count(), 140);
        let secret = "ghp_16C7e42F292c6912E7710c838347Ae178B4a";
        assert!(looks_secret(secret));
        assert_eq!(capture_body(ContentType::Code, secret), "Hidden");
        assert_eq!(capture_body(ContentType::Link, secret), secret);
    }
}
