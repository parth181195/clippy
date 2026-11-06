/// The v0.4.2 schema, verbatim from `desktop/electron/db.ts` `SCHEMA_V1` at tag
/// v0.4.2. Clippy's database file is shared with Electron, so any change here
/// must be additive (spec §5.2).
const schemaV1 = r'''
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

-- This desktop's own ed25519 identity. Single row, keyed 'self'.
-- Generated once on first launch by device-identity.ts; never exported.
CREATE TABLE IF NOT EXISTS device_identity (
    k           TEXT PRIMARY KEY,
    device_id   TEXT NOT NULL,
    public_key  BLOB NOT NULL,
    private_key BLOB NOT NULL,
    created_at  INTEGER NOT NULL
);

-- Per-target outbox for sends to a paired device that's currently offline.
-- Entries are flushed FIFO on reconnect and purged when > 24h old on launch.
CREATE TABLE IF NOT EXISTS outbox (
    id               INTEGER PRIMARY KEY AUTOINCREMENT,
    target_device_id TEXT NOT NULL,
    kind             TEXT NOT NULL,          -- 'text' | 'image' | 'file' | 'resend'
    clip_id          INTEGER REFERENCES clips(id) ON DELETE SET NULL,
    payload_blob     BLOB,
    meta_json        TEXT,
    created_at       INTEGER NOT NULL,
    attempts         INTEGER NOT NULL DEFAULT 0,
    last_error       TEXT
);
CREATE INDEX IF NOT EXISTS idx_outbox_target
    ON outbox(target_device_id, created_at);

-- Two-factor codes. secret_enc is an Electron safeStorage blob (OS keyring
-- key); secret_fp is sha256(normalised secret) for duplicate detection.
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
''';
