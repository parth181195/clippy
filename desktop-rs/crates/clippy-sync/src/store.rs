//! The sync tables, read and written as v0.4.2 and 0.5 do (paired_devices, device_identity,
//! outbox), the desktop's identity, HELLO's signature, and which clips may sync.

use anyhow::Result;
use base64::Engine;
use base64::engine::general_purpose::STANDARD as B64;
use clippy_core::db::Db;
use clippy_core::model::{ClipDto, ContentType, now_ms};
use clippy_core::secret::is_masked_clip;
use ed25519_dalek::{Signature, SigningKey, Verifier, VerifyingKey};
use rusqlite::{OptionalExtension, params};
use serde_json::{Value, json};

use crate::wire::{Envelope, INLINE_LIMIT, random_bytes};

/// A paired phone (paired_devices, v0.4.2's columns).
#[derive(Clone, Debug, PartialEq)]
pub struct PairedDevice {
    pub device_id: String,
    pub name: String,
    pub local_label: Option<String>,
    pub os: Option<String>,
    pub app_version: Option<String>,
    pub pubkey: Vec<u8>,
    pub psk: Vec<u8>,
    pub paired_at: i64,
    pub last_seen: i64,
}

impl PairedDevice {
    /// What the person calls it: the local label, else the phone's name.
    pub fn label(&self) -> String {
        self.local_label.as_deref().map(str::trim).filter(|l| !l.is_empty()).unwrap_or(&self.name).to_string()
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct OutboxEntry {
    pub id: i64,
    pub device_id: String,
    pub clip_id: Option<i64>,
    pub created_at: i64,
}

/// This desktop: `clippy-desktop-` + 16 hex, and its ed25519 key (libsodium's 64-byte secret:
/// seed ‖ public).
pub struct Identity {
    pub device_id: String,
    pub public_key: [u8; 32],
    pub signing: SigningKey,
}

fn cut(s: Option<&str>, n: usize) -> Option<String> {
    s.map(|s| s.chars().take(n).collect())
}

/// Paired phones that aren't revoked, in v0.4.2's order.
pub fn paired_devices(db: &Db) -> Vec<PairedDevice> {
    let Ok(mut st) = db.conn().prepare(
        "SELECT device_id, name, local_label, device_os, app_version, pubkey, psk, paired_at, last_seen
         FROM paired_devices WHERE is_revoked = 0 ORDER BY primary_device DESC, last_seen DESC",
    ) else {
        return Vec::new();
    };
    st.query_map([], |r| {
        Ok(PairedDevice {
            device_id: r.get(0)?,
            name: r.get(1)?,
            local_label: r.get(2)?,
            os: r.get(3)?,
            app_version: r.get(4)?,
            pubkey: r.get(5)?,
            psk: r.get(6)?,
            paired_at: r.get(7)?,
            last_seen: r.get(8)?,
        })
    })
    .map(|rows| rows.flatten().collect())
    .unwrap_or_default()
}

/// A pairing: keeps the label and the primary flag, and un-revokes.
pub fn save_pairing(db: &Db, device_id: &str, name: &str, pubkey: &[u8], psk: &[u8], now: i64, os: Option<&str>, app_version: Option<&str>) -> Result<()> {
    db.conn().execute(
        "INSERT INTO paired_devices(device_id, name, pubkey, psk, paired_at, last_seen, device_os, app_version)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?) ON CONFLICT(device_id) DO UPDATE SET name = excluded.name,
         pubkey = excluded.pubkey, psk = excluded.psk, paired_at = excluded.paired_at, last_seen = excluded.last_seen,
         is_revoked = 0, device_os = coalesce(excluded.device_os, device_os),
         app_version = coalesce(excluded.app_version, app_version)",
        params![device_id, name, pubkey, psk, now, now, cut(os, 60), cut(app_version, 30)],
    )?;
    Ok(())
}

/// A HELLO: last seen, and the phone's os and version when it says them.
pub fn mark_seen(db: &Db, device_id: &str, now: i64, os: Option<&str>, app_version: Option<&str>) {
    let _ = db.conn().execute(
        "UPDATE paired_devices SET last_seen = ?, device_os = coalesce(?, device_os), app_version = coalesce(?, app_version) WHERE device_id = ?",
        params![now, cut(os, 60), cut(app_version, 30), device_id],
    );
}

pub fn set_pubkey(db: &Db, device_id: &str, pubkey: &[u8]) {
    let _ = db.conn().execute("UPDATE paired_devices SET pubkey = ? WHERE device_id = ?", params![pubkey, device_id]);
}

/// v0.4.2's legacy heal: a row keyed under another id takes the HELLO's id, only when that id has
/// no row of its own.
pub fn heal_device_id(db: &Db, from: &str, to: &str) -> bool {
    if from == to {
        return false;
    }
    let taken = db.conn().query_row("SELECT 1 FROM paired_devices WHERE device_id = ?", [to], |_| Ok(())).optional().ok().flatten().is_some();
    !taken && db.conn().execute("UPDATE paired_devices SET device_id = ? WHERE device_id = ?", [to, from]).unwrap_or(0) > 0
}

/// The local label; blank clears it.
pub fn rename_device(db: &Db, device_id: &str, label: &str) {
    let label = Some(label.trim()).filter(|l| !l.is_empty());
    let _ = db.conn().execute("UPDATE paired_devices SET local_label = ? WHERE device_id = ?", params![label, device_id]);
}

pub fn delete_pairing(db: &Db, device_id: &str) {
    let _ = db.conn().execute("DELETE FROM paired_devices WHERE device_id = ?", [device_id]);
    let _ = db.conn().execute("DELETE FROM outbox WHERE target_device_id = ?", [device_id]);
}

/// This desktop's identity: v0.4.2's row, or one made in its format.
pub fn device_identity(db: &Db) -> Result<Identity> {
    let row: Option<(String, Vec<u8>, Vec<u8>)> = db
        .conn()
        .query_row("SELECT device_id, public_key, private_key FROM device_identity WHERE k = 'self'", [], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))
        .optional()?;
    if let Some((device_id, public, private)) = row
        && private.len() >= 32
    {
        let seed: [u8; 32] = private[..32].try_into()?;
        let signing = SigningKey::from_bytes(&seed);
        let public_key = public.as_slice().try_into().unwrap_or(signing.verifying_key().to_bytes());
        return Ok(Identity { device_id, public_key, signing });
    }
    let seed: [u8; 32] = random_bytes();
    let signing = SigningKey::from_bytes(&seed);
    let public_key = signing.verifying_key().to_bytes();
    let device_id = format!("clippy-desktop-{}", hex::encode(random_bytes::<8>()));
    let secret = [seed.as_slice(), &public_key].concat();
    db.conn().execute(
        "INSERT INTO device_identity(k, device_id, public_key, private_key, created_at) VALUES ('self', ?, ?, ?, ?)",
        params![device_id, public_key.as_slice(), secret, now_ms()],
    )?;
    Ok(Identity { device_id, public_key, signing })
}

/// HELLO's signature: ed25519, detached, over `"<device_id>|<env.ts>|<nonce as sent>"`.
pub fn hello_signature_ok(pubkey: &[u8], device_id: &str, ts: i64, nonce: &str, signature: &[u8]) -> bool {
    let (Ok(pk), Ok(sig)) = (<[u8; 32]>::try_from(pubkey), <[u8; 64]>::try_from(signature)) else { return false };
    let Ok(key) = VerifyingKey::from_bytes(&pk) else { return false };
    key.verify(format!("{device_id}|{ts}|{nonce}").as_bytes(), &Signature::from_bytes(&sig)).is_ok()
}

// ── Outbox ──

/// Queues a clip for a phone that's away; false when it's already queued. `created_at` keeps a
/// requeued send's place.
pub fn enqueue_resend(db: &Db, device_id: &str, clip_id: i64, now: i64, created_at: Option<i64>) -> bool {
    let queued = db
        .conn()
        .query_row("SELECT 1 FROM outbox WHERE target_device_id = ? AND clip_id = ? AND kind = 'resend'", params![device_id, clip_id], |_| Ok(()))
        .optional()
        .ok()
        .flatten()
        .is_some();
    if queued {
        return false;
    }
    db.conn()
        .execute("INSERT INTO outbox(target_device_id, kind, clip_id, created_at) VALUES (?, 'resend', ?, ?)", params![device_id, clip_id, created_at.unwrap_or(now)])
        .is_ok()
}

pub fn outbox_for(db: &Db, device_id: &str) -> Vec<OutboxEntry> {
    let Ok(mut st) = db
        .conn()
        .prepare("SELECT id, target_device_id, clip_id, created_at FROM outbox WHERE target_device_id = ? ORDER BY created_at ASC, id ASC")
    else {
        return Vec::new();
    };
    st.query_map([device_id], |r| Ok(OutboxEntry { id: r.get(0)?, device_id: r.get(1)?, clip_id: r.get(2)?, created_at: r.get(3)? }))
        .map(|rows| rows.flatten().collect())
        .unwrap_or_default()
}

pub fn outbox_count(db: &Db, device_id: &str) -> i64 {
    db.conn().query_row("SELECT count(*) FROM outbox WHERE target_device_id = ?", [device_id], |r| r.get(0)).unwrap_or(0)
}

pub fn remove_outbox(db: &Db, id: i64) {
    let _ = db.conn().execute("DELETE FROM outbox WHERE id = ?", [id]);
}

pub fn bump_outbox(db: &Db, id: i64, error: &str) {
    let _ = db.conn().execute("UPDATE outbox SET attempts = attempts + 1, last_error = ? WHERE id = ?", params![error, id]);
}

/// Drops entries older than 24 h (v0.4.2, at every launch).
pub fn purge_outbox(db: &Db, now: i64) {
    let _ = db.conn().execute("DELETE FROM outbox WHERE created_at < ?", [now - 24 * 60 * 60 * 1000]);
}

// ── What syncs ──

/// What a CLIP_NEW or a file carries: one clip's content.
pub struct SyncContent {
    pub kind: ContentType,
    pub mime: String,
    pub content: Vec<u8>,
    pub hash: String,
    pub preview: String,
}

pub fn sync_content(db: &Db, id: i64) -> Option<SyncContent> {
    db.conn()
        .query_row("SELECT content_type, mime, content, content_hash, preview FROM clips WHERE id = ?", [id], |r| {
            Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?, r.get::<_, Vec<u8>>(2)?, r.get::<_, String>(3)?, r.get::<_, Option<String>>(4)?))
        })
        .optional()
        .ok()
        .flatten()
        .and_then(|(t, mime, content, hash, preview)| {
            Some(SyncContent { kind: ContentType::parse(&t)?, mime, content, hash, preview: preview.unwrap_or_default() })
        })
}

/// Text, links, code, colours and emoji travel as CLIP_NEW.
pub fn text_shaped(t: ContentType) -> bool {
    matches!(t, ContentType::Text | ContentType::Link | ContentType::Code | ContentType::Color | ContentType::Emoji)
}

/// A PEM or PGP private key anywhere in the stored content, found by SQLite without reading it
/// here (the preview holds only the first 280 characters).
fn holds_private_key(db: &Db, id: i64) -> bool {
    db.conn()
        .query_row(
            "SELECT 1 FROM clips WHERE id = ? AND instr(CAST(content AS BLOB), CAST('-----BEGIN' AS BLOB)) > 0
             AND instr(CAST(content AS BLOB), CAST('PRIVATE KEY' AS BLOB)) > 0",
            [id],
            |_| Ok(()),
        )
        .optional()
        .ok()
        .flatten()
        .is_some()
}

/// The one never-sync rule: text-shaped, not what the panel masks (revealed or not), and no
/// private key past the preview. Gates auto-sync, the backfill, Send and the outbox.
pub fn syncable(db: &Db, c: &ClipDto) -> bool {
    text_shaped(c.content_type)
        && !is_masked_clip(c)
        && !(matches!(c.content_type, ContentType::Text | ContentType::Code) && c.byte_size > c.preview.len() as i64 && holds_private_key(db, c.id))
}

/// The history backfill: the `limit` newest syncable clips of at most 4096 bytes, oldest first;
/// with `since`, only newer ones. A skipped secret's place goes to an older eligible clip.
pub fn backfill_ids(db: &Db, limit: usize, since: Option<i64>) -> Vec<i64> {
    let mut out = Vec::new();
    let mut offset = 0;
    while out.len() < limit {
        let page: Vec<i64> = db
            .conn()
            .prepare(
                "SELECT id FROM clips WHERE content_type IN ('text','link','code','color','emoji') AND length(content) <= ?
                 AND created_at > ? ORDER BY created_at DESC, id DESC LIMIT 100 OFFSET ?",
            )
            .and_then(|mut st| st.query_map(params![INLINE_LIMIT as i64, since.unwrap_or(-1), offset], |r| r.get(0)).map(|r| r.flatten().collect()))
            .unwrap_or_default();
        for &id in &page {
            if let Ok(Some(c)) = db.summary_of(id)
                && syncable(db, &c)
            {
                out.push(id);
                if out.len() == limit {
                    break;
                }
            }
        }
        if page.len() < 100 {
            break;
        }
        offset += 100;
    }
    out.reverse();
    out
}

/// A CLIP_NEW for a clip's content: inlined up to 4096 bytes, or always (Send sends any size).
pub fn clip_new(c: &SyncContent, inline_all: bool) -> Envelope {
    let preview: String = {
        // At most 280 UTF-16 units.
        let mut n = 0;
        c.preview.chars().take_while(|ch| {
            n += ch.len_utf16();
            n <= 280
        })
        .collect()
    };
    let mut payload = json!({"kind": c.kind.as_str(), "mime": c.mime, "preview": preview, "hash": c.hash});
    if inline_all || c.content.len() <= INLINE_LIMIT {
        payload["content_inline"] = Value::String(B64.encode(&c.content));
    }
    Envelope::new("clipboard", "CLIP_NEW", payload)
}

/// An incoming CLIP_NEW's clip, or None when v0.4.2 wouldn't keep it: one of the five kinds,
/// inlined, valid base64. (kind, mime, content, preview)
pub fn incoming_clip(e: &Envelope) -> Option<(ContentType, String, Vec<u8>, String)> {
    let kind = e.str("kind")?;
    if !["text", "link", "code", "color", "emoji"].contains(&kind) {
        return None;
    }
    let inline = e.str("content_inline").filter(|s| !s.is_empty())?;
    let bytes = B64.decode(inline).ok()?;
    let preview = match e.str("preview").filter(|p| !p.is_empty()) {
        Some(p) => p.to_string(),
        None => String::from_utf8_lossy(&bytes[..bytes.len().min(1120)]).into_owned(),
    };
    let mime = e.str("mime").filter(|m| !m.is_empty()).unwrap_or("text/plain").to_string();
    Some((ContentType::parse(kind)?, mime, bytes, preview.chars().take(280).collect()))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn hello_signatures_match_libsodium() {
        // PyNaCl: crypto_sign_seed_keypair([7; 32]), crypto_sign over "phone-1|1735000000000|bm9uY2U=".
        let pk = B64.decode("6kpsY+KcUgq+9VB7Ey7F+ZVHdq6+vnuSQh7qaRRG0iw=").unwrap();
        let sig = B64.decode("PPvZjC/0VNtxdl36vDlamquKs3dFtqPDm6+OG4UBLVQgtGo8Z6+gG1qXIlfaHiEy0p3MTcRK0p7vD7p7oqauDA==").unwrap();
        assert!(hello_signature_ok(&pk, "phone-1", 1735000000000, "bm9uY2U=", &sig));
        assert!(!hello_signature_ok(&pk, "phone-1", 1735000000001, "bm9uY2U=", &sig));
        assert!(!hello_signature_ok(&pk[..31], "phone-1", 1735000000000, "bm9uY2U=", &sig));
        // libsodium's secret key is seed ‖ public: the same key from the seed.
        assert_eq!(SigningKey::from_bytes(&[7; 32]).verifying_key().to_bytes().as_slice(), pk.as_slice());
    }

    #[test]
    fn identity_is_made_once_and_kept() {
        let db = Db::open_in_memory().unwrap();
        let a = device_identity(&db).unwrap();
        let b = device_identity(&db).unwrap();
        assert!(a.device_id.starts_with("clippy-desktop-") && a.device_id.len() == 31);
        assert_eq!((a.device_id, a.public_key), (b.device_id, b.public_key));
    }

    #[test]
    fn pairing_outbox_and_backfill() {
        let db = Db::open_in_memory().unwrap();
        save_pairing(&db, "p1", "Pixel", &[1; 32], &[2; 32], 100, Some("Android 15"), None).unwrap();
        rename_device(&db, "p1", "  My phone ");
        let d = paired_devices(&db);
        assert_eq!((d.len(), d[0].label().as_str(), d[0].os.as_deref()), (1, "My phone", Some("Android 15")));
        let c = db.insert_clip(ContentType::Text, b"hello there", "text/plain", "hello there", None, 10, None, None).unwrap();
        let secret = db.insert_clip(ContentType::Text, b"ghp_abcdefghijklmnopqrstuvwxyz0123", "text/plain", "ghp_abcdefghijklmnopqrstuvwxyz0123", None, 11, None, None).unwrap();
        assert!(enqueue_resend(&db, "p1", c.id, 50, None));
        assert!(!enqueue_resend(&db, "p1", c.id, 51, None), "already queued");
        assert_eq!(outbox_count(&db, "p1"), 1);
        assert_eq!(backfill_ids(&db, 50, None), vec![c.id], "the token never syncs");
        let _ = secret;
        let e = clip_new(&sync_content(&db, c.id).unwrap(), false);
        assert_eq!(e.str("content_inline"), Some(B64.encode(b"hello there").as_str()));
        let back = incoming_clip(&e).unwrap();
        assert_eq!((back.0, back.2.as_slice()), (ContentType::Text, b"hello there".as_slice()));
        delete_pairing(&db, "p1");
        assert!(paired_devices(&db).is_empty());
        assert_eq!(outbox_count(&db, "p1"), 0);
    }
}
