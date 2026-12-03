//! Two-factor codes: the one place secrets are decrypted. A port of 0.5's
//! `codes/codes_service.dart` over v0.4.2's `otp_codes` table. The panel gets metadata and
//! generated codes, never a secret. The cipher (Electron's safeStorage) is the platform's.

use anyhow::{Result, anyhow};
use rusqlite::{OptionalExtension, params};
use sha2::{Digest, Sha256};

use crate::db::Db;
use crate::otp::{OtpAlgorithm, OtpKind, OtpParams, generate, is_valid_base32, norm_secret, seconds_remaining};
use crate::otpauth::{EnteDisplay, ParsedOtp, parse_ente_display, parse_otpauth};

/// Electron's safeStorage, as the platform has it.
pub trait Cipher {
    /// There's a key to encrypt with.
    fn available(&self) -> bool;
    fn encrypt(&self, plain: &str) -> Result<Vec<u8>>;
    fn decrypt(&self, blob: &[u8]) -> Result<String>;
    /// There is a key, but it's locked away for now (a locked keyring).
    fn locked(&self) -> bool {
        false
    }
    /// Codes opened without a key: ask for it again, with the system's own dialog.
    fn unlock(&self) {}
    /// Why there's no key, in the words every screen uses.
    fn problem(&self) -> String {
        "No key to encrypt codes with — codes can’t be stored.".into()
    }
}

/// A code's metadata: what the panel may know.
#[derive(Clone, Debug, PartialEq)]
pub struct CodeEntry {
    pub id: i64,
    pub issuer: String,
    pub account: String,
    pub kind: OtpKind,
    pub algorithm: OtpAlgorithm,
    pub digits: u32,
    pub period: u32,
    pub counter: u64,
    pub pinned: bool,
    pub tags: Vec<String>,
}

/// The code to show now: `code` is None when the secret can't be read (`broken`).
#[derive(Clone, Debug, PartialEq)]
pub struct CodeNow {
    pub id: i64,
    pub code: Option<String>,
    pub next: Option<String>,
    pub remaining: u32,
    pub broken: bool,
}

pub struct CodeInput {
    pub issuer: String,
    pub account: String,
    pub params: OtpParams,
}

pub fn secret_fingerprint(secret: &str) -> String {
    hex::encode(Sha256::digest(norm_secret(secret).as_bytes()))
}

/// The issuer a code is stored under: its own, else its account, else "Unnamed".
pub fn stored_issuer(issuer: &str, account: &str) -> String {
    if !issuer.trim().is_empty() {
        issuer.trim().into()
    } else if !account.trim().is_empty() {
        account.trim().into()
    } else {
        "Unnamed".into()
    }
}

struct Row {
    entry: CodeEntry,
    secret_enc: Vec<u8>,
}

const COLUMNS: &str = "id, issuer, account, kind, algorithm, digits, period, counter, pinned, tags_json, secret_enc";

fn row(r: &rusqlite::Row) -> rusqlite::Result<Row> {
    let tags: String = r.get(9)?;
    let algorithm: String = r.get(4)?;
    Ok(Row {
        entry: CodeEntry {
            id: r.get(0)?,
            issuer: r.get(1)?,
            account: r.get::<_, Option<String>>(2)?.unwrap_or_default(),
            kind: OtpKind::parse(&r.get::<_, String>(3)?),
            algorithm: OtpAlgorithm::parse(&algorithm).unwrap_or(OtpAlgorithm::Sha1),
            digits: r.get::<_, i64>(5)? as u32,
            period: r.get::<_, i64>(6)? as u32,
            counter: r.get::<_, i64>(7)? as u64,
            pinned: r.get::<_, i64>(8)? != 0,
            tags: serde_json::from_str::<Vec<serde_json::Value>>(&tags)
                .unwrap_or_default()
                .into_iter()
                .filter_map(|t| t.as_str().map(str::to_string))
                .collect(),
        },
        secret_enc: r.get(10)?,
    })
}

/// Pinned first, then position, then issuer A–Z.
fn rows(db: &Db) -> Result<Vec<Row>> {
    let mut st = db.conn().prepare(&format!("SELECT {COLUMNS} FROM otp_codes ORDER BY pinned DESC, position ASC, issuer COLLATE NOCASE ASC"))?;
    let out = st.query_map([], row)?.collect::<rusqlite::Result<Vec<_>>>()?;
    Ok(out)
}

fn row_of(db: &Db, id: i64) -> Result<Option<Row>> {
    Ok(db.conn().query_row(&format!("SELECT {COLUMNS} FROM otp_codes WHERE id = ?"), [id], row).optional()?)
}

fn params_of(r: &Row, cipher: &dyn Cipher, counter: Option<u64>) -> Result<OtpParams> {
    let e = &r.entry;
    Ok(OtpParams {
        kind: e.kind,
        secret: cipher.decrypt(&r.secret_enc)?,
        algorithm: e.algorithm,
        digits: e.digits,
        period: e.period,
        counter: counter.unwrap_or(e.counter),
    })
}

pub fn list(db: &Db) -> Result<Vec<CodeEntry>> {
    Ok(rows(db)?.into_iter().map(|r| r.entry).collect())
}

pub fn count(db: &Db) -> Result<i64> {
    Ok(db.conn().query_row("SELECT count(*) FROM otp_codes", [], |r| r.get(0))?)
}

/// Every code now, with the next one in the last 5 s when `show_next`.
pub fn now(db: &Db, cipher: &dyn Cipher, now_ms: i64, show_next: bool) -> Result<Vec<CodeNow>> {
    Ok(rows(db)?
        .into_iter()
        .map(|r| {
            let id = r.entry.id;
            let made = params_of(&r, cipher, None).and_then(|p| {
                let code = generate(&p, now_ms)?;
                if p.kind == OtpKind::Hotp {
                    return Ok(CodeNow { id, code: Some(code), next: None, remaining: 0, broken: false });
                }
                let left = seconds_remaining(p.period, now_ms);
                let next = if show_next && left <= 5 { Some(generate(&p, now_ms + p.period as i64 * 1000)?) } else { None };
                Ok(CodeNow { id, code: Some(code), next, remaining: left, broken: false })
            });
            made.unwrap_or(CodeNow { id, code: None, next: None, remaining: 0, broken: true })
        })
        .collect())
}

/// The code to paste or copy now; stamps `last_used_at`.
pub fn code_for(db: &Db, cipher: &dyn Cipher, id: i64, now_ms: i64) -> Option<String> {
    let r = row_of(db, id).ok()??;
    let code = generate(&params_of(&r, cipher, None).ok()?, now_ms).ok()?;
    let _ = db.conn().execute("UPDATE otp_codes SET last_used_at = ? WHERE id = ?", params![now_ms, id]);
    Some(code)
}

/// HOTP: advance the counter.
pub fn hotp_next(db: &Db, id: i64) -> Result<()> {
    db.conn().execute("UPDATE otp_codes SET counter = counter + 1 WHERE id = ? AND kind = 'hotp'", [id])?;
    Ok(())
}

/// Compared as stored, so a code added with no issuer is found again.
pub fn is_duplicate(db: &Db, secret: &str, issuer: &str, account: &str) -> Result<bool> {
    Ok(db
        .conn()
        .query_row(
            "SELECT 1 FROM otp_codes WHERE secret_fp = ? AND issuer = ? COLLATE NOCASE AND account = ? COLLATE NOCASE",
            params![secret_fingerprint(secret), stored_issuer(issuer, account), account.trim()],
            |_| Ok(()),
        )
        .optional()?
        .is_some())
}

fn insert(db: &Db, cipher: &dyn Cipher, p: &OtpParams, issuer: &str, account: &str, d: Option<&EnteDisplay>, now_ms: i64) -> Result<i64> {
    let next: i64 = db.conn().query_row("SELECT coalesce(max(position), -1) + 1 FROM otp_codes", [], |r| r.get(0))?;
    let position = (next as f64 + d.and_then(|d| d.position).unwrap_or(0.0)).round() as i64;
    let tags = serde_json::to_string(&d.map(|d| d.tags.clone()).unwrap_or_default())?;
    let note = d.and_then(|d| d.note.clone()).filter(|n| !n.is_empty());
    db.conn().execute(
        "INSERT INTO otp_codes(issuer, account, kind, algorithm, digits, period, counter, secret_enc, secret_fp, pinned,
         position, tags_json, note, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
        params![
            stored_issuer(issuer, account),
            account.trim(),
            p.kind.as_str(),
            p.algorithm.as_str(),
            p.digits,
            p.period,
            p.counter as i64,
            cipher.encrypt(&norm_secret(&p.secret))?,
            secret_fingerprint(&p.secret),
            d.is_some_and(|d| d.pinned) as i64,
            position,
            tags,
            note,
            now_ms
        ],
    )?;
    Ok(db.conn().last_insert_rowid())
}

/// Add by hand. Err is the person's reason.
pub fn add(db: &Db, cipher: &dyn Cipher, c: &CodeInput, now_ms: i64) -> std::result::Result<i64, String> {
    if !cipher.available() {
        return Err(cipher.problem());
    }
    if !is_valid_base32(&c.params.secret) {
        return Err("The secret isn’t valid base32.".into());
    }
    if is_duplicate(db, &c.params.secret, &c.issuer, &c.account).map_err(|e| e.to_string())? {
        return Err("This code is already in Clippy.".into());
    }
    insert(db, cipher, &c.params, &c.issuer, &c.account, None, now_ms).map_err(|e| e.to_string())
}

/// Add an `otpauth://` link.
pub fn add_uri(db: &Db, cipher: &dyn Cipher, uri: &str, now_ms: i64) -> std::result::Result<i64, String> {
    if !cipher.available() {
        return Err(cipher.problem());
    }
    let p = parse_otpauth(uri)?;
    if is_duplicate(db, &p.params.secret, &p.issuer, &p.account).map_err(|e| e.to_string())? {
        return Err("This code is already in Clippy.".into());
    }
    insert(db, cipher, &p.params, &p.issuer, &p.account, None, now_ms).map_err(|e| e.to_string())
}

/// Import's commit: in order, keeping Ente's pin, tags, note and order; duplicates skipped.
/// Returns how many went in.
pub fn import_all(db: &Db, cipher: &dyn Cipher, items: &[ParsedOtp], now_ms: i64) -> Result<usize> {
    if !cipher.available() {
        return Err(anyhow!(cipher.problem()));
    }
    let mut n = 0;
    for p in items {
        if is_duplicate(db, &p.params.secret, &p.issuer, &p.account)? {
            continue;
        }
        insert(db, cipher, &p.params, &p.issuer, &p.account, p.display.as_ref(), now_ms)?;
        n += 1;
    }
    Ok(n)
}

pub fn set_pinned(db: &Db, id: i64, pinned: bool) -> Result<()> {
    db.conn().execute("UPDATE otp_codes SET pinned = ? WHERE id = ?", params![pinned as i64, id])?;
    Ok(())
}

pub fn rename(db: &Db, id: i64, issuer: &str) -> Result<()> {
    let issuer = if issuer.trim().is_empty() { "Unnamed" } else { issuer.trim() };
    db.conn().execute("UPDATE otp_codes SET issuer = ? WHERE id = ?", params![issuer, id])?;
    Ok(())
}

pub fn reorder(db: &mut Db, ids: &[i64]) -> Result<()> {
    let tx = db.conn_mut().transaction()?;
    for (i, id) in ids.iter().enumerate() {
        tx.execute("UPDATE otp_codes SET position = ? WHERE id = ?", params![i as i64, id])?;
    }
    tx.commit()?;
    Ok(())
}

pub fn delete(db: &Db, id: i64) -> Result<()> {
    db.conn().execute("DELETE FROM otp_codes WHERE id = ?", [id])?;
    Ok(())
}

// ── Ente Auth's plain exports ──

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum EnteInput {
    ShareLink,
    Encrypted,
    Plain,
    Unrecognised,
}

#[derive(Debug, Default)]
pub struct EnteParse {
    pub items: Vec<ParsedOtp>,
    pub trashed: usize,
    pub invalid: usize,
}

fn strip_bom(s: &str) -> &str {
    s.strip_prefix('\u{feff}').unwrap_or(s)
}

fn json_items(v: &serde_json::Value) -> Option<&Vec<serde_json::Value>> {
    v.get("items").and_then(|i| i.as_array())
}

pub fn detect_ente_input(content: &str) -> EnteInput {
    let t = strip_bom(content).trim();
    if t.is_empty() {
        return EnteInput::Unrecognised;
    }
    if t.starts_with('{') {
        let Ok(json) = serde_json::from_str::<serde_json::Value>(t) else { return EnteInput::Unrecognised };
        if json.get("encryptedData").is_some_and(|v| v.is_string()) && json.get("kdfParams").is_some_and(|v| v.is_object()) {
            return EnteInput::Encrypted;
        }
        if json_items(&json).is_some_and(|i| i.iter().any(|x| x.get("rawData").is_some_and(|r| r.is_string()))) {
            return EnteInput::Plain;
        }
        return EnteInput::Unrecognised;
    }
    let lines: Vec<&str> = t.lines().map(str::trim).filter(|l| !l.is_empty()).collect();
    let otp = lines.iter().filter(|l| l.to_lowercase().starts_with("otpauth://")).count();
    if otp > 0 && otp * 2 > lines.len() {
        return EnteInput::Plain;
    }
    // Share links hold short-lived codes, never secrets.
    let share = regex::Regex::new(r"(?i)\bhttps?://(?:[a-z0-9-]+\.)*ente\.(?:io|com)/share(?:[/?#]|\s|$)").unwrap();
    if share.is_match(t) {
        return EnteInput::ShareLink;
    }
    EnteInput::Unrecognised
}

/// One otpauth:// URI per line (or comma-separated), or `{"items":[{"rawData"}]}`; trashed codes
/// and bad lines are skipped and counted.
pub fn parse_ente_plain(text: &str) -> EnteParse {
    let mut r = EnteParse::default();
    let add = |raw: Option<&str>, display: Option<&serde_json::Value>, r: &mut EnteParse| {
        let Some(raw) = raw else {
            r.invalid += 1;
            return;
        };
        let Ok(mut p) = parse_otpauth(raw) else {
            r.invalid += 1;
            return;
        };
        // Ente's JSON importer prefers the item's own display.
        if let Some(d) = display.and_then(parse_ente_display) {
            p.display = Some(d);
        }
        if p.display.as_ref().is_some_and(|d| d.trashed) {
            r.trashed += 1;
            return;
        }
        r.items.push(p);
    };
    let t = strip_bom(text).trim();
    if t.starts_with('{')
        && let Ok(json) = serde_json::from_str::<serde_json::Value>(t)
        && let Some(items) = json_items(&json)
    {
        for item in items {
            if item.is_object() {
                add(item.get("rawData").and_then(|v| v.as_str()), item.get("display"), &mut r);
            } else {
                r.invalid += 1;
            }
        }
        return r;
    }
    for line in t.split(['\n', '\r']).flat_map(split_commas).map(str::trim).filter(|l| !l.is_empty()) {
        add(Some(line), None, &mut r);
    }
    r
}

/// Comma-separated links on one line: split before each `otpauth://` that follows a comma.
fn split_commas(line: &str) -> Vec<&str> {
    let lower = line.to_lowercase();
    let mut cuts = vec![0];
    let mut from = 0;
    while let Some(i) = lower[from..].find("otpauth://") {
        let at = from + i;
        if at > 0 && lower[..at].trim_end().ends_with(',') {
            cuts.push(at);
        }
        from = at + 1;
    }
    let mut out = Vec::new();
    for (k, &start) in cuts.iter().enumerate() {
        let end = cuts.get(k + 1).copied().unwrap_or(line.len());
        let piece = line[start..end].trim_end();
        out.push(piece.strip_suffix(',').unwrap_or(piece));
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Reversible but not secret: enough to test the store.
    struct Plain;
    impl Cipher for Plain {
        fn available(&self) -> bool {
            true
        }
        fn encrypt(&self, plain: &str) -> Result<Vec<u8>> {
            Ok([b"t1".as_slice(), plain.as_bytes()].concat())
        }
        fn decrypt(&self, blob: &[u8]) -> Result<String> {
            blob.strip_prefix(b"t1").map(|b| String::from_utf8_lossy(b).into_owned()).ok_or_else(|| anyhow!("not ours"))
        }
    }

    fn db() -> Db {
        Db::open_in_memory().unwrap()
    }

    #[test]
    fn add_list_and_generate() {
        let db = db();
        let id = add_uri(&db, &Plain, "otpauth://totp/GitHub:me?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&issuer=GitHub&digits=8", 0).unwrap();
        assert_eq!(add_uri(&db, &Plain, "otpauth://totp/GitHub:me?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&issuer=GitHub", 0).unwrap_err(), "This code is already in Clippy.");
        let l = list(&db).unwrap();
        assert_eq!((l.len(), l[0].issuer.as_str(), l[0].digits), (1, "GitHub", 8));
        let n = now(&db, &Plain, 59_000, true).unwrap();
        assert_eq!(n[0].code.as_deref(), Some("94287082"));
        assert_eq!(n[0].remaining, 1);
        assert!(n[0].next.is_some());
        assert_eq!(code_for(&db, &Plain, id, 59_000).as_deref(), Some("94287082"));
    }

    #[test]
    fn unreadable_secrets_are_broken_not_errors() {
        let db = db();
        db.conn()
            .execute(
                "INSERT INTO otp_codes(issuer, kind, secret_enc, secret_fp, created_at) VALUES ('X', 'totp', x'763131', 'fp', 0)",
                [],
            )
            .unwrap();
        let n = now(&db, &Plain, 0, false).unwrap();
        assert!(n[0].broken && n[0].code.is_none());
    }

    #[test]
    fn order_pin_rename_delete() {
        let mut db = db();
        let a = add_uri(&db, &Plain, "otpauth://totp/A?secret=JBSWY3DP", 0).unwrap();
        let b = add_uri(&db, &Plain, "otpauth://totp/B?secret=JBSWY3DQ", 0).unwrap();
        set_pinned(&db, b, true).unwrap();
        assert_eq!(list(&db).unwrap()[0].id, b);
        set_pinned(&db, b, false).unwrap();
        reorder(&mut db, &[b, a]).unwrap();
        assert_eq!(list(&db).unwrap()[0].id, b);
        rename(&db, a, "  ").unwrap();
        assert!(list(&db).unwrap().iter().any(|c| c.issuer == "Unnamed"));
        delete(&db, a).unwrap();
        assert_eq!(count(&db).unwrap(), 1);
    }

    #[test]
    fn ente_plain() {
        assert_eq!(detect_ente_input("otpauth://totp/A?secret=JBSWY3DP\notpauth://totp/B?secret=JBSWY3DQ"), EnteInput::Plain);
        assert_eq!(detect_ente_input(r#"{"encryptedData":"x","kdfParams":{}}"#), EnteInput::Encrypted);
        assert_eq!(detect_ente_input("https://auth.ente.io/share?x"), EnteInput::ShareLink);
        let r = parse_ente_plain("otpauth://totp/A?secret=JBSWY3DP, otpauth://totp/B?secret=JBSWY3DQ\nnonsense\n");
        assert_eq!((r.items.len(), r.invalid), (2, 1));
        let json = r#"{"items":[{"rawData":"otpauth://totp/A?secret=JBSWY3DP","display":{"pinned":true,"tags":["t"]}},{"rawData":"otpauth://totp/B?secret=JBSWY3DQ","display":{"trashed":true}}]}"#;
        let r = parse_ente_plain(json);
        assert_eq!((r.items.len(), r.trashed), (1, 1));
        assert!(r.items[0].display.as_ref().unwrap().pinned);
        let db = db();
        assert_eq!(import_all(&db, &Plain, &r.items, 0).unwrap(), 1);
        assert!(list(&db).unwrap()[0].pinned);
    }
}
