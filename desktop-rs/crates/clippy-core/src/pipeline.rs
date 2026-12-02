//! What happens to a fresh copy. Port of `desktop/electron/pipeline.ts`.

use anyhow::Result;

use crate::db::Db;
use crate::detect::detect_text;
use crate::model::{ContentType, now_ms};

/// One clipboard change, as the platform layer reports it.
#[derive(Debug, Clone, PartialEq)]
pub enum ClipboardEvent {
    Text { content: String, mime: String },
    Image { png: Vec<u8> },
}

/// A clip that was stored for the first time.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct NewClip {
    pub id: i64,
    pub content_type: ContentType,
}

/// Stores `ev` unless the focused app is excluded. Returns the clip when it is new; a copy of
/// something already in history changes nothing (same as Electron).
pub fn handle(
    db: &Db,
    ev: &ClipboardEvent,
    focused_app: Option<&str>,
    excluded_apps: &[String],
    history_size: i64,
) -> Result<Option<NewClip>> {
    if let Some(app) = focused_app {
        let app = app.to_lowercase();
        if excluded_apps.iter().any(|a| a.to_lowercase() == app) {
            return Ok(None);
        }
    }
    match ev {
        ClipboardEvent::Text { content, mime } => {
            let ct = detect_text(content, focused_app);
            // JS `slice(0, 280)` counts UTF-16 units; counting chars differs only for astral
            // characters at the cut, which is harmless for a preview.
            let preview: String = content.chars().take(280).collect();
            let ins = db.insert_clip(ct, content.as_bytes(), mime, &preview, focused_app, now_ms(), None, None)?;
            if !ins.was_new {
                return Ok(None);
            }
            db.prune(history_size)?;
            Ok(Some(NewClip { id: ins.id, content_type: ct }))
        }
        ClipboardEvent::Image { png } => {
            let preview = format!("Image {} bytes", png.len());
            let ins = db.insert_clip(ContentType::Image, png, "image/png", &preview, focused_app, now_ms(), None, None)?;
            if !ins.was_new {
                return Ok(None);
            }
            // Electron stores the PNG itself as the thumbnail; the panel scales it.
            db.set_thumbnail(ins.id, png)?;
            db.prune(history_size)?;
            Ok(Some(NewClip { id: ins.id, content_type: ContentType::Image }))
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn text(s: &str) -> ClipboardEvent {
        ClipboardEvent::Text { content: s.into(), mime: "text/plain".into() }
    }

    #[test]
    fn stores_new_text_once() {
        let db = Db::open_in_memory().unwrap();
        let first = handle(&db, &text("https://a.b/"), Some("firefox"), &[], 500).unwrap().unwrap();
        assert_eq!(first.content_type, ContentType::Link);
        assert_eq!(handle(&db, &text("https://a.b/"), None, &[], 500).unwrap(), None);
    }

    #[test]
    fn skips_excluded_apps_case_insensitively() {
        let db = Db::open_in_memory().unwrap();
        let excl = db.excluded_apps().unwrap();
        assert_eq!(handle(&db, &text("hunter2"), Some("KeePassXC"), &excl, 500).unwrap(), None);
        assert_eq!(db.history_count().unwrap(), 0);
    }

    #[test]
    fn images_get_a_thumbnail_and_prune_runs() {
        let db = Db::open_in_memory().unwrap();
        let old = handle(&db, &text("one"), None, &[], 1).unwrap().unwrap();
        db.bump_clip(old.id, 1).unwrap(); // clearly older than the image
        let img = handle(&db, &ClipboardEvent::Image { png: vec![1, 2, 3] }, None, &[], 1).unwrap().unwrap();
        assert_eq!(db.thumbnail(img.id).unwrap(), Some(vec![1, 2, 3]));
        assert_eq!(db.history_count().unwrap(), 1);
    }
}
