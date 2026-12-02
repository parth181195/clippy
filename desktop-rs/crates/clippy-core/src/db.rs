//! The history database. Same file, schema and migrations as `desktop/electron/db.ts`, so the
//! Rust app opens an existing Electron profile in place. Clip queries mirror `ipc.ts`.

use std::cell::RefCell;
use std::collections::HashMap;
use std::path::{Path, PathBuf};

use anyhow::{Context, Result, bail};
use rusqlite::{Connection, OptionalExtension, params};
use sha2::{Digest, Sha256};

use crate::detect::detect_text;
use crate::model::{
    ActionKind, ClipActionDto, ClipCounts, ClipDto, ContentType, ListClipsArgs, now_ms,
};

/// Verbatim `SCHEMA_V1` from db.ts. Every statement is `IF NOT EXISTS` / `OR IGNORE`.
const SCHEMA_V1: &str = r#"
PRAGMA journal_mode = WAL;
PRAGMA foreign_keys = ON;

CREATE TABLE IF NOT EXISTS clips (
    id           INTEGER PRIMARY KEY AUTOINCREMENT,
    content_type TEXT NOT NULL CHECK (content_type IN
                  ('text','image','link','code','color','emoji','file')),
    content      BLOB NOT NULL,
    mime         TEXT NOT NULL,
    content_hash TEXT NOT NULL,
    preview      TEXT,
    source_app   TEXT,
    is_favorite  INTEGER NOT NULL DEFAULT 0,
    is_pinned    INTEGER NOT NULL DEFAULT 0,
    created_at   INTEGER NOT NULL,
    UNIQUE (content_hash)
);
CREATE INDEX IF NOT EXISTS idx_clips_created ON clips(created_at DESC);
CREATE INDEX IF NOT EXISTS idx_clips_panel_order
    ON clips(is_pinned DESC, is_favorite DESC, created_at DESC);

CREATE TABLE IF NOT EXISTS clip_representations (
    clip_id INTEGER NOT NULL REFERENCES clips(id) ON DELETE CASCADE,
    mime    TEXT NOT NULL,
    content BLOB NOT NULL,
    PRIMARY KEY (clip_id, mime)
);

CREATE TABLE IF NOT EXISTS clip_thumbnails (
    clip_id   INTEGER PRIMARY KEY REFERENCES clips(id) ON DELETE CASCADE,
    png_bytes BLOB NOT NULL
);

CREATE TABLE IF NOT EXISTS clip_actions (
    id           INTEGER PRIMARY KEY AUTOINCREMENT,
    content_type TEXT NOT NULL,
    label        TEXT NOT NULL,
    kind         TEXT NOT NULL,
    params_json  TEXT NOT NULL DEFAULT '{}',
    is_default   INTEGER NOT NULL DEFAULT 0,
    sort_order   INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS link_previews (
    clip_id     INTEGER PRIMARY KEY REFERENCES clips(id) ON DELETE CASCADE,
    title       TEXT,
    description TEXT,
    favicon_png BLOB,
    og_image    BLOB,
    fetched_at  INTEGER NOT NULL,
    status      TEXT NOT NULL
);

CREATE VIRTUAL TABLE IF NOT EXISTS clips_fts USING fts5 (
    preview, content='clips', content_rowid='id'
);
CREATE TRIGGER IF NOT EXISTS clips_ai AFTER INSERT ON clips BEGIN
    INSERT INTO clips_fts(rowid, preview) VALUES (new.id, new.preview);
END;
CREATE TRIGGER IF NOT EXISTS clips_ad AFTER DELETE ON clips BEGIN
    INSERT INTO clips_fts(clips_fts, rowid, preview) VALUES ('delete', old.id, old.preview);
END;
CREATE TRIGGER IF NOT EXISTS clips_au AFTER UPDATE ON clips BEGIN
    INSERT INTO clips_fts(clips_fts, rowid, preview) VALUES ('delete', old.id, old.preview);
    INSERT INTO clips_fts(rowid, preview) VALUES (new.id, new.preview);
END;

CREATE TABLE IF NOT EXISTS settings (
    key   TEXT PRIMARY KEY,
    value TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS excluded_apps (
    app_id TEXT PRIMARY KEY
);

CREATE TABLE IF NOT EXISTS paired_devices (
    device_id TEXT PRIMARY KEY,
    name      TEXT NOT NULL,
    pubkey    BLOB NOT NULL,
    psk       BLOB NOT NULL,
    paired_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS device_identity (
    k           TEXT PRIMARY KEY,
    device_id   TEXT NOT NULL,
    public_key  BLOB NOT NULL,
    private_key BLOB NOT NULL,
    created_at  INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS outbox (
    id               INTEGER PRIMARY KEY AUTOINCREMENT,
    target_device_id TEXT NOT NULL,
    kind             TEXT NOT NULL,
    clip_id          INTEGER REFERENCES clips(id) ON DELETE SET NULL,
    payload_blob     BLOB,
    meta_json        TEXT,
    created_at       INTEGER NOT NULL,
    attempts         INTEGER NOT NULL DEFAULT 0,
    last_error       TEXT
);
CREATE INDEX IF NOT EXISTS idx_outbox_target
    ON outbox(target_device_id, created_at);

CREATE TABLE IF NOT EXISTS otp_codes (
    id          INTEGER PRIMARY KEY AUTOINCREMENT,
    issuer      TEXT NOT NULL,
    account     TEXT NOT NULL DEFAULT '',
    kind        TEXT NOT NULL CHECK (kind IN ('totp','hotp','steam')),
    algorithm   TEXT NOT NULL DEFAULT 'SHA1',
    digits      INTEGER NOT NULL DEFAULT 6,
    period      INTEGER NOT NULL DEFAULT 30,
    counter     INTEGER NOT NULL DEFAULT 0,
    secret_enc  BLOB NOT NULL,
    secret_fp   TEXT NOT NULL,
    pinned      INTEGER NOT NULL DEFAULT 0,
    position    INTEGER NOT NULL DEFAULT 0,
    tags_json   TEXT NOT NULL DEFAULT '[]',
    note        TEXT,
    created_at  INTEGER NOT NULL,
    last_used_at INTEGER
);

INSERT OR IGNORE INTO excluded_apps(app_id) VALUES
    ('keepassxc'), ('bitwarden'), ('1password'), ('gnome-keyring');

INSERT OR IGNORE INTO clip_actions(id, content_type, label, kind, params_json, is_default, sort_order)
    VALUES (1, 'link', 'Open in browser', 'open_url', '{}', 1, 0);
"#;

/// Columns the Electron app added after v1, as (table, column, ALTER statement).
const COLUMN_MIGRATIONS: &[(&str, &str, &str)] = &[
    ("paired_devices", "last_seen", "ALTER TABLE paired_devices ADD COLUMN last_seen INTEGER NOT NULL DEFAULT 0"),
    ("paired_devices", "auto_sync_outgoing", "ALTER TABLE paired_devices ADD COLUMN auto_sync_outgoing INTEGER NOT NULL DEFAULT 1"),
    ("paired_devices", "device_kind", "ALTER TABLE paired_devices ADD COLUMN device_kind TEXT NOT NULL DEFAULT 'phone'"),
    ("paired_devices", "primary_device", "ALTER TABLE paired_devices ADD COLUMN primary_device INTEGER NOT NULL DEFAULT 0"),
    ("paired_devices", "is_revoked", "ALTER TABLE paired_devices ADD COLUMN is_revoked INTEGER NOT NULL DEFAULT 0"),
    ("paired_devices", "dnd_window", "ALTER TABLE paired_devices ADD COLUMN dnd_window TEXT"),
    ("paired_devices", "local_label", "ALTER TABLE paired_devices ADD COLUMN local_label TEXT"),
    ("paired_devices", "device_os", "ALTER TABLE paired_devices ADD COLUMN device_os TEXT"),
    ("paired_devices", "app_version", "ALTER TABLE paired_devices ADD COLUMN app_version TEXT"),
    ("clips", "source_device_id", "ALTER TABLE clips ADD COLUMN source_device_id TEXT"),
    ("clips", "source_device_name", "ALTER TABLE clips ADD COLUMN source_device_name TEXT"),
];

pub fn sha256_hex(bytes: &[u8]) -> String {
    hex::encode(Sha256::digest(bytes))
}

/// Where the Electron app keeps its database: `<userData>/clippy/clippy.db`, with Electron's
/// userData named after the package (`clippy`).
pub fn electron_db_path() -> Option<PathBuf> {
    electron_user_data_dir().map(|d| d.join("clippy").join("clippy.db"))
}

/// Electron's `app.getPath('userData')` for this app.
pub fn electron_user_data_dir() -> Option<PathBuf> {
    if cfg!(windows) {
        std::env::var_os("APPDATA").map(|a| PathBuf::from(a).join("clippy"))
    } else {
        std::env::var_os("XDG_CONFIG_HOME")
            .map(PathBuf::from)
            .or_else(|| std::env::var_os("HOME").map(|h| PathBuf::from(h).join(".config")))
            .map(|c| c.join("clippy"))
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Inserted {
    pub id: i64,
    pub was_new: bool,
}

pub struct Db {
    conn: Connection,
    /// Thumbnail sizes learnt from PNG headers, so lists never read blobs.
    thumb_sizes: RefCell<HashMap<i64, (u32, u32)>>,
    /// Full image sizes, read once each.
    content_sizes: RefCell<HashMap<i64, Option<(u32, u32)>>>,
}

/// Thumbnails are at most this many pixels on their longest side (0.5's `kThumbMax`).
pub const THUMB_MAX: u32 = 320;

/// The FTS5 query for what the person typed: every word a quoted prefix term, so FTS syntax
/// (`"`, `*`, `-`, `NEAR(`, `AND`…) is searched as plain text and can't throw. Words with no
/// letter or digit are dropped, since the tokenizer indexes neither. (0.5 `fts.dart`.)
pub fn fts_query(text: &str) -> Option<String> {
    let terms: Vec<String> = text
        .split_whitespace()
        .filter(|t| t.chars().any(char::is_alphanumeric))
        .map(|t| format!("\"{}\"*", t.replace('"', "\"\"")))
        .collect();
    (!terms.is_empty()).then(|| terms.join(" "))
}

/// "Image 1280×400", as 0.5 writes image previews. v0.4.2 wrote "Image N bytes".
fn preview_size(preview: &str) -> Option<(u32, u32)> {
    let rest = preview.strip_prefix("Image ")?;
    let (w, h) = rest.split_once('×')?;
    Some((w.parse().ok()?, h.parse().ok()?))
}

/// Width and height from a PNG IHDR's first 8 bytes (file bytes 17–24).
fn ihdr_size(b: &[u8]) -> Option<(u32, u32)> {
    let w = u32::from_be_bytes(b.get(0..4)?.try_into().ok()?);
    let h = u32::from_be_bytes(b.get(4..8)?.try_into().ok()?);
    (w > 0 && h > 0).then_some((w, h))
}

/// An encoded image's size, from its header.
pub fn image_dimensions(bytes: &[u8]) -> Option<(u32, u32)> {
    image::ImageReader::new(std::io::Cursor::new(bytes)).with_guessed_format().ok()?.into_dimensions().ok()
}

/// A PNG at most [`THUMB_MAX`] px on its longest side, never scaled up.
pub fn make_thumbnail(bytes: &[u8]) -> Option<Vec<u8>> {
    let img = image::load_from_memory(bytes).ok()?;
    let (w, h) = (img.width(), img.height());
    let scale = (THUMB_MAX as f64 / w.max(h) as f64).min(1.0);
    let (tw, th) = (((w as f64 * scale).round() as u32).max(1), ((h as f64 * scale).round() as u32).max(1));
    let small = if scale < 1.0 { img.resize_exact(tw, th, image::imageops::FilterType::Triangle) } else { img };
    let mut out = Vec::new();
    small.write_to(&mut std::io::Cursor::new(&mut out), image::ImageFormat::Png).ok()?;
    Some(out)
}

impl Db {
    pub fn open(path: &Path) -> Result<Db> {
        if let Some(dir) = path.parent() {
            std::fs::create_dir_all(dir).with_context(|| format!("creating {}", dir.display()))?;
        }
        let conn = Connection::open(path).with_context(|| format!("opening {}", path.display()))?;
        Self::init(conn)
    }

    pub fn open_in_memory() -> Result<Db> {
        Self::init(Connection::open_in_memory()?)
    }

    fn init(conn: Connection) -> Result<Db> {
        // better-sqlite3 waits up to 5 s on a locked database by default; match it.
        conn.busy_timeout(std::time::Duration::from_secs(5))?;
        conn.execute_batch(SCHEMA_V1).context("applying schema")?;
        let db = Db { conn, thumb_sizes: RefCell::new(HashMap::new()), content_sizes: RefCell::new(HashMap::new()) };
        db.run_migrations().context("running migrations")?;
        Ok(db)
    }

    fn has_column(&self, table: &str, column: &str) -> Result<bool> {
        let mut stmt = self.conn.prepare(&format!("PRAGMA table_info({table})"))?;
        let names = stmt.query_map([], |r| r.get::<_, String>(1))?;
        for name in names {
            if name? == column {
                return Ok(true);
            }
        }
        Ok(false)
    }

    fn run_migrations(&self) -> Result<()> {
        for (table, column, sql) in COLUMN_MIGRATIONS {
            if !self.has_column(table, column)? {
                self.conn.execute_batch(sql)?;
            }
        }
        // v0.4: exclude authenticator apps once, existing users included.
        let done: Option<String> = self
            .conn
            .query_row("SELECT value FROM settings WHERE key = 'migr_excl_authenticators'", [], |r| r.get(0))
            .optional()?;
        if done.is_none() {
            self.conn.execute_batch(
                "INSERT OR IGNORE INTO excluded_apps(app_id) VALUES ('io.ente.auth'), ('ente_auth'), ('com.belmoussaoui.Authenticator');
                 INSERT OR REPLACE INTO settings(key, value) VALUES ('migr_excl_authenticators', '1');",
            )?;
        }
        Ok(())
    }

    pub fn conn(&self) -> &Connection {
        &self.conn
    }

    pub fn conn_mut(&mut self) -> &mut Connection {
        &mut self.conn
    }

    // ── Clips ──

    /// Inserts a clip unless one with the same content hash exists.
    #[allow(clippy::too_many_arguments)]
    pub fn insert_clip(
        &self,
        content_type: ContentType,
        content: &[u8],
        mime: &str,
        preview: &str,
        source_app: Option<&str>,
        now: i64,
        source_device_id: Option<&str>,
        source_device_name: Option<&str>,
    ) -> Result<Inserted> {
        let hash = sha256_hex(content);
        let existing: Option<i64> = self
            .conn
            .query_row("SELECT id FROM clips WHERE content_hash = ?", [&hash], |r| r.get(0))
            .optional()?;
        if let Some(id) = existing {
            return Ok(Inserted { id, was_new: false });
        }
        self.conn.execute(
            "INSERT INTO clips(content_type, content, mime, content_hash, preview, source_app, created_at, source_device_id, source_device_name)
             VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
            params![content_type.as_str(), content, mime, hash, preview, source_app, now, source_device_id, source_device_name],
        )?;
        Ok(Inserted { id: self.conn.last_insert_rowid(), was_new: true })
    }

    /// Moves an existing clip to the top of the history.
    pub fn bump_clip(&self, id: i64, now: i64) -> Result<()> {
        self.conn.execute("UPDATE clips SET created_at = ? WHERE id = ?", params![now, id])?;
        Ok(())
    }

    /// Deletes the oldest non-favorite clips beyond `history_size`. Pins don't protect from
    /// pruning; only favorites do.
    pub fn prune(&self, history_size: i64) -> Result<usize> {
        let total: i64 = self.conn.query_row("SELECT count(*) FROM clips", [], |r| r.get(0))?;
        if total <= history_size {
            return Ok(0);
        }
        Ok(self.conn.execute(
            "DELETE FROM clips WHERE id IN (
               SELECT id FROM clips WHERE is_favorite = 0 ORDER BY created_at ASC LIMIT ?
             )",
            [total - history_size],
        )?)
    }

    pub fn add_representation(&self, clip_id: i64, mime: &str, content: &[u8]) -> Result<()> {
        self.conn.execute(
            "INSERT OR REPLACE INTO clip_representations(clip_id, mime, content) VALUES (?, ?, ?)",
            params![clip_id, mime, content],
        )?;
        Ok(())
    }

    pub fn set_thumbnail(&self, clip_id: i64, png: &[u8]) -> Result<()> {
        self.conn.execute(
            "INSERT OR REPLACE INTO clip_thumbnails(clip_id, png_bytes) VALUES (?, ?)",
            params![clip_id, png],
        )?;
        if let Some(size) = png.get(16..24).and_then(ihdr_size) {
            self.thumb_sizes.borrow_mut().insert(clip_id, size);
        }
        Ok(())
    }

    pub fn thumbnail(&self, clip_id: i64) -> Result<Option<Vec<u8>>> {
        Ok(self
            .conn
            .query_row("SELECT png_bytes FROM clip_thumbnails WHERE clip_id = ?", [clip_id], |r| r.get(0))
            .optional()?)
    }

    pub fn favicon(&self, clip_id: i64) -> Result<Option<Vec<u8>>> {
        Ok(self
            .conn
            .query_row("SELECT favicon_png FROM link_previews WHERE clip_id = ?", [clip_id], |r| r.get(0))
            .optional()?
            .flatten())
    }

    /// A link clip's URL when it has no preview yet (tried once, whatever came of it).
    pub fn link_needing_preview(&self, clip_id: i64) -> Result<Option<String>> {
        let url: Option<Vec<u8>> = self
            .conn
            .query_row(
                "SELECT c.content FROM clips c WHERE c.id = ? AND c.content_type = 'link'
                 AND NOT EXISTS (SELECT 1 FROM link_previews lp WHERE lp.clip_id = c.id)",
                [clip_id],
                |r| r.get(0),
            )
            .optional()?;
        Ok(url.map(|b| String::from_utf8_lossy(&b).into_owned()))
    }

    /// The newest `limit` links without a preview.
    pub fn links_without_preview(&self, limit: i64) -> Result<Vec<i64>> {
        let mut st = self.conn.prepare(
            "SELECT id FROM clips c WHERE c.content_type = 'link'
             AND NOT EXISTS (SELECT 1 FROM link_previews lp WHERE lp.clip_id = c.id)
             ORDER BY c.created_at DESC LIMIT ?",
        )?;
        let rows = st.query_map([limit], |r| r.get(0))?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    /// What a fetch found: `status` is ok, timeout, error or blocked; stored whatever it was, so
    /// it's never retried.
    pub fn save_preview(&self, clip_id: i64, status: &str, title: Option<&str>, description: Option<&str>, favicon_png: Option<&[u8]>, now: i64) -> Result<()> {
        self.conn.execute(
            "INSERT OR REPLACE INTO link_previews(clip_id, title, description, favicon_png, fetched_at, status) VALUES (?, ?, ?, ?, ?, ?)",
            params![clip_id, title, description, favicon_png, now, status],
        )?;
        Ok(())
    }

    /// The clip's bytes; with `mime`, that representation if one is stored.
    pub fn clip_content(&self, id: i64, mime: Option<&str>) -> Result<Vec<u8>> {
        if let Some(mime) = mime {
            let rep: Option<Vec<u8>> = self
                .conn
                .query_row(
                    "SELECT content FROM clip_representations WHERE clip_id = ? AND mime = ?",
                    params![id, mime],
                    |r| r.get(0),
                )
                .optional()?;
            if let Some(rep) = rep {
                return Ok(rep);
            }
        }
        Ok(self
            .conn
            .query_row("SELECT content FROM clips WHERE id = ?", [id], |r| r.get(0))
            .optional()?
            .unwrap_or_default())
    }

    /// Content and mime of one clip, for pasting.
    pub fn clip_payload(&self, id: i64) -> Result<Option<(Vec<u8>, String)>> {
        Ok(self
            .conn
            .query_row("SELECT content, mime FROM clips WHERE id = ?", [id], |r| Ok((r.get(0)?, r.get(1)?)))
            .optional()?)
    }

    pub fn latest_clip_id(&self) -> Result<Option<i64>> {
        Ok(self
            .conn
            .query_row("SELECT id FROM clips ORDER BY created_at DESC LIMIT 1", [], |r| r.get(0))
            .optional()?)
    }

    // No blob is read for a list: `substr()` on a BLOB makes SQLite load all of it; `length()`
    // doesn't (0.5's memory gate).
    const SUMMARY_COLUMNS: &str = "SELECT c.id, c.content_type, c.preview, c.source_app, c.is_favorite, c.is_pinned, \
         c.created_at, c.source_device_name, c.mime, length(c.content) AS byte_size, \
         EXISTS (SELECT 1 FROM clip_thumbnails t WHERE t.clip_id = c.id) AS has_thumb, \
         NULL AS preview_title, 0 AS has_favicon FROM clips c";
    /// With link previews on: the title and whether there's an icon, never the icon itself.
    const PREVIEW_COLUMNS: &str = "SELECT c.id, c.content_type, c.preview, c.source_app, c.is_favorite, c.is_pinned, \
         c.created_at, c.source_device_name, c.mime, length(c.content) AS byte_size, \
         EXISTS (SELECT 1 FROM clip_thumbnails t WHERE t.clip_id = c.id) AS has_thumb, \
         lp.title AS preview_title, lp.favicon_png IS NOT NULL AS has_favicon \
         FROM clips c LEFT JOIN link_previews lp ON lp.clip_id = c.id AND lp.status = 'ok'";
    const PANEL_ORDER: &str = " ORDER BY c.is_pinned DESC, c.is_favorite DESC, c.created_at DESC";

    fn summary(&self, r: &rusqlite::Row) -> rusqlite::Result<ClipDto> {
        let id: i64 = r.get(0)?;
        let ct = ContentType::parse(&r.get::<_, String>(1)?).unwrap_or(ContentType::Text);
        let preview: String = r.get::<_, Option<String>>(2)?.unwrap_or_default();
        let size = (ct == ContentType::Image)
            .then(|| preview_size(&preview).or_else(|| self.thumb_sizes.borrow().get(&id).copied()))
            .flatten();
        Ok(ClipDto {
            id,
            content_type: ct,
            preview,
            source_app: r.get(3)?,
            is_favorite: r.get::<_, i64>(4)? == 1,
            is_pinned: r.get::<_, i64>(5)? == 1,
            created_at: r.get(6)?,
            source_device_name: r.get(7)?,
            mime: r.get(8)?,
            byte_size: r.get::<_, Option<i64>>(9)?.unwrap_or(0),
            has_thumbnail: r.get::<_, i64>(10)? == 1,
            thumb_width: size.map(|s| s.0),
            thumb_height: size.map(|s| s.1),
            preview_title: r.get(11)?,
            has_favicon: r.get::<_, Option<i64>>(12)?.unwrap_or(0) == 1,
        })
    }

    fn where_clause(args: &ListClipsArgs) -> (String, Vec<rusqlite::types::Value>) {
        let mut parts: Vec<&str> = Vec::new();
        let mut values: Vec<rusqlite::types::Value> = Vec::new();
        if let Some(q) = args.search.as_deref().and_then(fts_query) {
            parts.push("c.id IN (SELECT rowid FROM clips_fts WHERE clips_fts MATCH ?)");
            values.push(q.into());
        }
        if let Some(t) = args.content_type {
            parts.push("c.content_type = ?");
            values.push(t.as_str().to_string().into());
        }
        if args.favorites_only {
            parts.push("c.is_favorite = 1");
        }
        if let Some(d) = args.date {
            let (since, until) = d.range_ms(args.now.unwrap_or_else(now_ms));
            parts.push("c.created_at >= ?");
            values.push(since.into());
            if let Some(until) = until {
                parts.push("c.created_at < ?");
                values.push(until.into());
            }
        }
        let clause = if parts.is_empty() { String::new() } else { format!(" WHERE {}", parts.join(" AND ")) };
        (clause, values)
    }

    /// What the panel lists: pinned, then favourites, then newest, at most `limit` (500).
    pub fn list_clips(&self, args: &ListClipsArgs) -> Result<Vec<ClipDto>> {
        let (clause, mut values) = Self::where_clause(args);
        let cols = if args.previews { Self::PREVIEW_COLUMNS } else { Self::SUMMARY_COLUMNS };
        values.push(args.limit.unwrap_or(500).into());
        let sql = format!("{cols}{clause}{} LIMIT ?", Self::PANEL_ORDER);
        let mut stmt = self.conn.prepare(&sql)?;
        let rows = stmt.query_map(rusqlite::params_from_iter(values), |r| self.summary(r))?;
        Ok(rows.collect::<rusqlite::Result<Vec<_>>>()?)
    }

    /// How many clips `args` matches, uncapped: the placeholder's count while a filter is set.
    pub fn count_clips(&self, args: &ListClipsArgs) -> Result<i64> {
        let (clause, values) = Self::where_clause(args);
        Ok(self
            .conn
            .query_row(&format!("SELECT count(*) FROM clips c{clause}"), rusqlite::params_from_iter(values), |r| r.get(0))?)
    }

    /// One clip's summary, listed or not.
    pub fn summary_of(&self, id: i64) -> Result<Option<ClipDto>> {
        let sql = format!("{} WHERE c.id = ?", Self::SUMMARY_COLUMNS);
        Ok(self.conn.query_row(&sql, [id], |r| self.summary(r)).optional()?)
    }

    /// Every thumbnail's size from its PNG header, learnt for the list. Reads 8 bytes of each.
    pub fn learn_thumbnail_sizes(&self) -> Result<usize> {
        let mut stmt = self.conn.prepare("SELECT clip_id, substr(png_bytes, 17, 8) FROM clip_thumbnails")?;
        let rows = stmt.query_map([], |r| Ok((r.get::<_, i64>(0)?, r.get::<_, Option<Vec<u8>>>(1)?)))?;
        let mut sizes = self.thumb_sizes.borrow_mut();
        for row in rows {
            let (id, ihdr) = row?;
            if let Some(size) = ihdr.as_deref().and_then(ihdr_size) {
                sizes.insert(id, size);
            }
        }
        Ok(sizes.len())
    }

    /// An image clip's full size, read once from its content's header (the stage's W × H).
    pub fn image_size(&self, id: i64) -> Option<(u32, u32)> {
        if let Some(s) = self.content_sizes.borrow().get(&id) {
            return *s;
        }
        let content: Option<Vec<u8>> =
            self.conn.query_row("SELECT content FROM clips WHERE id = ?", [id], |r| r.get(0)).optional().ok().flatten();
        let size = content.as_deref().and_then(image_dimensions);
        self.content_sizes.borrow_mut().insert(id, size);
        size
    }

    /// Image clips with no thumbnail (phone images; v0.4.2 stored them without one) and
    /// thumbnails larger than 320 px (v0.4.2 stored the full PNG as the "thumbnail"): what the
    /// start-up backfill rewrites, as 0.5 does.
    pub fn thumbnails_to_backfill(&self) -> Result<Vec<i64>> {
        self.learn_thumbnail_sizes()?;
        let mut ids: Vec<i64> = {
            let mut stmt = self.conn.prepare(
                "SELECT id FROM clips WHERE content_type = 'image'
                 AND NOT EXISTS (SELECT 1 FROM clip_thumbnails t WHERE t.clip_id = clips.id) ORDER BY id",
            )?;
            stmt.query_map([], |r| r.get(0))?.collect::<rusqlite::Result<_>>()?
        };
        let big = self.thumb_sizes.borrow().iter().filter(|(_, (w, h))| (*w).max(*h) > THUMB_MAX).map(|(id, _)| *id).collect::<Vec<_>>();
        ids.extend(big);
        ids.sort_unstable();
        ids.dedup();
        Ok(ids)
    }

    /// Rewrites one clip's thumbnail from its content (≤ 320 px). False when it isn't an image.
    pub fn rebuild_thumbnail(&self, id: i64) -> Result<bool> {
        let content: Option<Vec<u8>> = self.conn.query_row("SELECT content FROM clips WHERE id = ?", [id], |r| r.get(0)).optional()?;
        let Some(thumb) = content.as_deref().and_then(make_thumbnail) else { return Ok(false) };
        self.set_thumbnail(id, &thumb)?;
        Ok(true)
    }

    pub fn counts(&self) -> Result<ClipCounts> {
        let mut stmt = self
            .conn
            .prepare("SELECT content_type AS t, count(*) AS n, sum(is_favorite) AS f FROM clips GROUP BY content_type")?;
        let mut counts = ClipCounts::default();
        let rows = stmt.query_map([], |r| {
            Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)?, r.get::<_, Option<i64>>(2)?))
        })?;
        for row in rows {
            let (t, n, f) = row?;
            if let Some(t) = ContentType::parse(&t) {
                counts.by_type.push((t, n));
            }
            counts.all += n;
            counts.favorites += f.unwrap_or(0);
        }
        Ok(counts)
    }

    pub fn toggle_favorite(&self, id: i64) -> Result<bool> {
        self.conn.execute("UPDATE clips SET is_favorite = 1 - is_favorite WHERE id = ?", [id])?;
        Ok(self.conn.query_row("SELECT is_favorite FROM clips WHERE id = ?", [id], |r| r.get::<_, i64>(0))? == 1)
    }

    pub fn toggle_pin(&self, id: i64) -> Result<bool> {
        self.conn.execute("UPDATE clips SET is_pinned = 1 - is_pinned WHERE id = ?", [id])?;
        Ok(self.conn.query_row("SELECT is_pinned FROM clips WHERE id = ?", [id], |r| r.get::<_, i64>(0))? == 1)
    }

    /// Pinned and favorite clips need `force`.
    pub fn delete_clip(&self, id: i64, force: bool) -> Result<()> {
        if !force {
            let row: Option<(i64, i64)> = self
                .conn
                .query_row("SELECT is_pinned, is_favorite FROM clips WHERE id = ?", [id], |r| Ok((r.get(0)?, r.get(1)?)))
                .optional()?;
            let Some((pinned, favorite)) = row else { return Ok(()) };
            if pinned == 1 || favorite == 1 {
                bail!("clip is pinned or favorited; pass force=true");
            }
        }
        self.conn.execute("DELETE FROM clips WHERE id = ?", [id])?;
        Ok(())
    }

    /// Saves an edit as a new clip (the original stays). Text-shaped clips only.
    pub fn save_edited_clip(&self, original_id: i64, new_content: &str) -> Result<i64> {
        let row: Option<(String, String)> = self
            .conn
            .query_row("SELECT content_type, mime FROM clips WHERE id = ?", [original_id], |r| Ok((r.get(0)?, r.get(1)?)))
            .optional()?;
        let Some((ct, mime)) = row else { bail!("original clip not found") };
        let ct = ContentType::parse(&ct).filter(|t| t.is_text_shaped()).context("not editable type")?;
        let preview: String = new_content.chars().take(280).collect();
        Ok(self
            .insert_clip(ct, new_content.as_bytes(), &mime, &preview, Some("Clippy (edited)"), now_ms(), None, None)?
            .id)
    }

    /// Text of the given clips in order, skipping non-text ones; used by multi-paste and merge.
    pub fn texts_of(&self, ids: &[i64]) -> Result<Vec<String>> {
        let mut out = Vec::new();
        for &id in ids {
            if let Some((content, mime)) = self.clip_payload(id)?
                && mime.starts_with("text/")
            {
                out.push(String::from_utf8_lossy(&content).into_owned());
            }
        }
        Ok(out)
    }

    /// Joins two or more text clips into a new one; the originals stay.
    pub fn merge_clips(&self, ids: &[i64]) -> Result<Option<i64>> {
        let parts = self.texts_of(ids)?;
        if parts.len() < 2 {
            return Ok(None);
        }
        let text = parts.join("\n");
        let preview: String = text.chars().take(280).collect();
        let ins = self.insert_clip(
            detect_text(&text, None),
            text.as_bytes(),
            "text/plain",
            &preview,
            Some("Clippy (merged)"),
            now_ms(),
            None,
            None,
        )?;
        Ok(Some(ins.id))
    }

    /// Settings → Clear history: keeps favorites and pins.
    pub fn clear_history(&self) -> Result<usize> {
        Ok(self.conn.execute("DELETE FROM clips WHERE is_favorite = 0 AND is_pinned = 0", [])?)
    }

    /// What Clear history would delete: everything but favourites and pins.
    pub fn clearable_count(&self) -> Result<i64> {
        Ok(self.conn.query_row("SELECT count(*) FROM clips WHERE is_favorite = 0 AND is_pinned = 0", [], |r| r.get(0))?)
    }

    pub fn history_count(&self) -> Result<i64> {
        Ok(self.conn.query_row("SELECT count(*) FROM clips", [], |r| r.get(0))?)
    }

    // ── Exclusions ──

    pub fn excluded_apps(&self) -> Result<Vec<String>> {
        let mut stmt = self.conn.prepare("SELECT app_id FROM excluded_apps ORDER BY app_id")?;
        let rows = stmt.query_map([], |r| r.get(0))?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    pub fn add_exclusion(&self, app_id: &str) -> Result<()> {
        let id = app_id.trim().to_lowercase();
        if !id.is_empty() {
            self.conn.execute("INSERT OR IGNORE INTO excluded_apps(app_id) VALUES (?)", [id])?;
        }
        Ok(())
    }

    pub fn remove_exclusion(&self, app_id: &str) -> Result<()> {
        self.conn.execute("DELETE FROM excluded_apps WHERE app_id = ?", [app_id])?;
        Ok(())
    }

    // ── Per-type actions ──

    pub fn actions_for(&self, content_type: &str) -> Result<Vec<ClipActionDto>> {
        let mut stmt = self.conn.prepare(
            "SELECT id, content_type, label, kind, params_json, is_default FROM clip_actions
             WHERE content_type = ? ORDER BY is_default DESC, sort_order ASC",
        )?;
        let rows = stmt.query_map([content_type], action_from_row)?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    pub fn action(&self, id: i64) -> Result<Option<ClipActionDto>> {
        Ok(self
            .conn
            .query_row(
                "SELECT id, content_type, label, kind, params_json, is_default FROM clip_actions WHERE id = ?",
                [id],
                action_from_row,
            )
            .optional()?)
    }

    pub fn add_action(&self, content_type: &str, label: &str, command: &str, args: &[String]) -> Result<()> {
        let next: i64 = self.conn.query_row(
            "SELECT COALESCE(MAX(sort_order), 0) + 1 FROM clip_actions WHERE content_type = ?",
            [content_type],
            |r| r.get(0),
        )?;
        let label = if label.trim().is_empty() { command } else { label.trim() };
        let params_json = serde_json::json!({ "command": command.trim(), "args": args }).to_string();
        self.conn.execute(
            "INSERT INTO clip_actions(content_type, label, kind, params_json, is_default, sort_order)
             VALUES (?, ?, 'run_command', ?, 0, ?)",
            params![content_type, label, params_json, next],
        )?;
        Ok(())
    }

    pub fn remove_action(&self, id: i64) -> Result<()> {
        self.conn.execute("DELETE FROM clip_actions WHERE id = ?", [id])?;
        Ok(())
    }
}

fn action_from_row(r: &rusqlite::Row) -> rusqlite::Result<ClipActionDto> {
    let kind: String = r.get(3)?;
    let params_json: String = r.get(4)?;
    let params: serde_json::Value = serde_json::from_str(&params_json).unwrap_or_default();
    Ok(ClipActionDto {
        id: r.get(0)?,
        content_type: r.get(1)?,
        label: r.get(2)?,
        kind: if kind == "open_url" { ActionKind::OpenUrl } else { ActionKind::RunCommand },
        command: params.get("command").and_then(|v| v.as_str()).map(str::to_string),
        args: params
            .get("args")
            .and_then(|v| v.as_array())
            .map(|a| a.iter().filter_map(|x| x.as_str().map(str::to_string)).collect())
            .unwrap_or_default(),
        is_default: r.get::<_, i64>(5)? == 1,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn text(db: &Db, s: &str, t: i64) -> Inserted {
        db.insert_clip(detect_text(s, None), s.as_bytes(), "text/plain", s, None, t, None, None).unwrap()
    }

    #[test]
    fn fresh_db_has_seed_rows_and_migrated_columns() {
        let db = Db::open_in_memory().unwrap();
        let excl = db.excluded_apps().unwrap();
        for app in ["keepassxc", "bitwarden", "io.ente.auth", "com.belmoussaoui.Authenticator"] {
            assert!(excl.iter().any(|a| a == app), "{app}");
        }
        assert_eq!(db.actions_for("link").unwrap()[0].kind, ActionKind::OpenUrl);
        assert!(db.has_column("clips", "source_device_name").unwrap());
        assert!(db.has_column("paired_devices", "app_version").unwrap());
    }

    #[test]
    fn opening_twice_is_idempotent() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("clippy.db");
        Db::open(&path).unwrap();
        let db = Db::open(&path).unwrap();
        assert_eq!(db.excluded_apps().unwrap().len(), 7);
    }

    #[test]
    fn dedupes_by_content_hash() {
        let db = Db::open_in_memory().unwrap();
        let a = text(&db, "hello", 1);
        let b = text(&db, "hello", 2);
        assert!(a.was_new && !b.was_new);
        assert_eq!(a.id, b.id);
    }

    #[test]
    fn lists_pinned_then_favorites_then_newest_and_searches() {
        let db = Db::open_in_memory().unwrap();
        let old = text(&db, "alpha old", 1).id;
        let fav = text(&db, "beta fav", 2).id;
        let new = text(&db, "gamma new", 3).id;
        db.toggle_favorite(fav).unwrap();
        db.toggle_pin(old).unwrap();
        let ids: Vec<i64> = db.list_clips(&ListClipsArgs::default()).unwrap().iter().map(|c| c.id).collect();
        assert_eq!(ids, vec![old, fav, new]);
        let found = db.list_clips(&ListClipsArgs { search: Some("gam".into()), ..Default::default() }).unwrap();
        assert_eq!(found.len(), 1);
        assert_eq!(found[0].id, new);
        // Half-typed FTS syntax doesn't error.
        assert!(db.list_clips(&ListClipsArgs { search: Some("\"".into()), ..Default::default() }).is_ok());
    }

    #[test]
    fn fts_query_quotes_every_word() {
        assert_eq!(fts_query("hello wor").as_deref(), Some("\"hello\"* \"wor\"*"));
        assert_eq!(fts_query("say \"hi\" -x AND").as_deref(), Some("\"say\"* \"\"\"hi\"\"\"* \"-x\"* \"AND\"*"));
        assert_eq!(fts_query("  -- ** "), None);
    }

    #[test]
    fn date_token_and_count() {
        use crate::model::DateToken;
        let db = Db::open_in_memory().unwrap();
        let now = now_ms();
        text(&db, "fresh", now - 1000);
        text(&db, "ancient", now - 400 * 86_400_000);
        let today = ListClipsArgs { date: Some(DateToken::Today), now: Some(now), ..Default::default() };
        assert_eq!(db.list_clips(&today).unwrap().len(), 1);
        assert_eq!(db.count_clips(&today).unwrap(), 1);
        assert_eq!(db.count_clips(&ListClipsArgs::default()).unwrap(), 2);
    }

    #[test]
    fn prune_keeps_favorites() {
        let db = Db::open_in_memory().unwrap();
        let first = text(&db, "one", 1).id;
        db.toggle_favorite(first).unwrap();
        for (i, s) in ["two", "three", "four"].iter().enumerate() {
            text(&db, s, 2 + i as i64);
        }
        assert_eq!(db.prune(2).unwrap(), 2);
        let left: Vec<String> = db.list_clips(&ListClipsArgs::default()).unwrap().into_iter().map(|c| c.preview).collect();
        assert_eq!(left, vec!["one", "four"]);
    }

    #[test]
    fn delete_needs_force_for_pins_and_favorites() {
        let db = Db::open_in_memory().unwrap();
        let id = text(&db, "keep me", 1).id;
        db.toggle_pin(id).unwrap();
        assert!(db.delete_clip(id, false).is_err());
        db.delete_clip(id, true).unwrap();
        assert_eq!(db.history_count().unwrap(), 0);
    }

    #[test]
    fn merge_and_edit_make_new_clips() {
        let db = Db::open_in_memory().unwrap();
        let a = text(&db, "first", 1).id;
        let b = text(&db, "second", 2).id;
        let merged = db.merge_clips(&[a, b]).unwrap().unwrap();
        assert_eq!(db.clip_content(merged, None).unwrap(), b"first\nsecond");
        assert_eq!(db.merge_clips(&[a]).unwrap(), None);
        let edited = db.save_edited_clip(a, "first, edited").unwrap();
        assert_ne!(edited, a);
        assert_eq!(db.history_count().unwrap(), 4);
    }

    #[test]
    fn counts_by_type() {
        let db = Db::open_in_memory().unwrap();
        text(&db, "https://a.b/", 1);
        let t = text(&db, "plain", 2).id;
        db.toggle_favorite(t).unwrap();
        let c = db.counts().unwrap();
        assert_eq!((c.all, c.favorites), (2, 1));
        assert_eq!(c.of(ContentType::Link), 1);
        assert_eq!(c.of(ContentType::Image), 0);
    }

    #[test]
    fn actions_round_trip() {
        let db = Db::open_in_memory().unwrap();
        db.add_action("code", "", "code", &["--new-window".into()]).unwrap();
        let acts = db.actions_for("code").unwrap();
        assert_eq!(acts[0].label, "code");
        assert_eq!(acts[0].command.as_deref(), Some("code"));
        assert_eq!(acts[0].args, vec!["--new-window"]);
    }
}
