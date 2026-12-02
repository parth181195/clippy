//! File and image transfer with the phone: FILE_OFFER / ACCEPT / CHUNK / DONE / CANCEL. Port of
//! 0.5's `sync/transfers.dart`: at most 4 run at once, the rest wait in order; every failure
//! says why, and an outbound one can be retried. An offer is checked before anything is kept,
//! and a file is checked whole (size, chunks, sha256) before it lands.

use std::collections::HashMap;

use base64::Engine;
use base64::engine::general_purpose::STANDARD as B64;
use clippy_core::db::{Db, make_thumbnail};
use clippy_core::model::ContentType;
use serde_json::{Map, Value, json};
use sha2::{Digest, Sha256};

use crate::server::SessionId;
use crate::store;
use crate::wire::{CHUNK_SIZE, Envelope, MAX_FILE_SIZE, random_bytes};

/// How long a phone has to answer an offer, or between chunks.
const ANSWER_MS: i64 = 30_000;
/// How long a finished row stays on show.
const DONE_LINGER_MS: i64 = 1_500;
const SLOTS: usize = 4;
/// Chunks sent per poll: the UI polls every 25 ms, so about 5 MB/s, and memory stays flat.
const CHUNKS_PER_POLL: usize = 4;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Status {
    Waiting,
    Running,
    Done,
    Failed,
}

/// One file or image on its way, as the transfers pane shows it.
#[derive(Clone, Debug)]
pub struct Row {
    pub id: String,
    pub outbound: bool,
    pub name: String,
    pub device_name: String,
    pub size: u64,
    pub moved: u64,
    pub status: Status,
    pub failure: Option<String>,
    pub eta_secs: Option<u64>,
}

struct Transfer {
    id: String,
    outbound: bool,
    name: String,
    kind: String,
    device_id: String,
    device_name: String,
    size: u64,
    started: i64,
    clip_id: Option<i64>,
    moved: u64,
    chunks_moved: u64,
    status: Status,
    failure: Option<String>,
    rate: Option<u64>,
    session: Option<SessionId>,
    /// Outbound: the content, read when it's offered. Inbound: the buffer.
    content: Option<Vec<u8>>,
    got: Vec<bool>,
    hash: String,
    mime: String,
    /// Outbound: the next chunk to send, once accepted.
    next_chunk: Option<usize>,
    deadline: Option<i64>,
    done_at: Option<i64>,
}

/// What the transfers want the sync logic to do.
#[derive(Debug, PartialEq)]
pub enum Effect {
    Send(SessionId, Envelope),
    /// An outbound file whose phone went: back to its outbox.
    Requeue { device_id: String, clip_id: i64 },
    /// A received clip landed.
    Stored(i64),
}

#[derive(Default)]
pub struct Transfers {
    order: Vec<String>,
    all: HashMap<String, Transfer>,
    effects: Vec<Effect>,
    pub changed: bool,
}

fn ext(mime: &str) -> &'static str {
    match mime {
        "image/png" => "png",
        "image/jpeg" => "jpg",
        "image/gif" => "gif",
        "image/webp" => "webp",
        "application/pdf" => "pdf",
        _ => "bin",
    }
}

/// A name with no path in it.
pub fn bare_name(s: &str) -> String {
    let n = s.split(['/', '\\']).filter(|p| !p.is_empty()).next_back().unwrap_or("").trim();
    if n.is_empty() { "file".into() } else { n.into() }
}

fn env(kind: &str, payload: Value) -> Envelope {
    Envelope::new("file_transfer", kind, payload)
}

fn chunk_count(size: u64) -> usize {
    size.div_ceil(CHUNK_SIZE as u64) as usize
}

impl Transfers {
    pub fn take_effects(&mut self) -> Vec<Effect> {
        std::mem::take(&mut self.effects)
    }

    /// Running and waiting first, then at most 3 failed (newest kept).
    pub fn rows(&self) -> Vec<Row> {
        let list: Vec<&Transfer> = self.order.iter().filter_map(|id| self.all.get(id)).collect();
        let failed: Vec<&&Transfer> = list.iter().filter(|t| t.status == Status::Failed).collect();
        let skip = failed.len().saturating_sub(3);
        list.iter()
            .filter(|t| t.status != Status::Failed)
            .chain(failed.into_iter().skip(skip))
            .map(|t| Row {
                id: t.id.clone(),
                outbound: t.outbound,
                name: t.name.clone(),
                device_name: t.device_name.clone(),
                size: t.size,
                moved: t.moved,
                status: t.status,
                failure: t.failure.clone(),
                eta_secs: t.rate.filter(|r| *r > 0).map(|r| t.size.saturating_sub(t.moved) / r),
            })
            .collect()
    }

    fn running(&self) -> usize {
        self.all.values().filter(|t| t.status == Status::Running).count()
    }

    fn add(&mut self, t: Transfer) {
        if !self.all.contains_key(&t.id) {
            self.order.push(t.id.clone());
        }
        self.all.insert(t.id.clone(), t);
        self.changed = true;
    }

    fn remove(&mut self, id: &str) {
        self.all.remove(id);
        self.order.retain(|x| x != id);
        self.changed = true;
    }

    fn fail(&mut self, id: &str, why: &str, cancel_reason: Option<&str>) {
        let Some(t) = self.all.get_mut(id) else { return };
        if matches!(t.status, Status::Failed | Status::Done) {
            return;
        }
        t.status = Status::Failed;
        t.failure = Some(why.into());
        t.content = None;
        t.deadline = None;
        if let (Some(reason), Some(sid)) = (cancel_reason, t.session) {
            self.effects.push(Effect::Send(sid, env("FILE_CANCEL", json!({"transfer_id": id, "reason": reason}))));
        }
        self.changed = true;
    }

    fn done(&mut self, id: &str, now: i64) {
        if let Some(t) = self.all.get_mut(id) {
            t.status = Status::Done;
            t.content = None;
            t.deadline = None;
            t.done_at = Some(now);
            self.changed = true;
        }
    }

    /// v0.4.2's shape (ms in hex, 12 hex), unique here.
    fn new_id(&self, now: i64) -> String {
        loop {
            let id = format!("{now:x}-{}", hex::encode(random_bytes::<6>()));
            if !self.all.contains_key(&id) {
                return id;
            }
        }
    }

    /// Sends a clip's image or file to one phone. Its size comes from the row; the bytes are read
    /// when it's offered.
    pub fn send(&mut self, db: &Db, clip_id: i64, device_id: &str, device_name: &str, now: i64) -> String {
        let c = db.summary_of(clip_id).ok().flatten();
        let id = self.new_id(now);
        let kind = if c.as_ref().is_some_and(|c| c.content_type == ContentType::Image) { "image" } else { "file" };
        let name = match &c {
            None => "file".into(),
            Some(c) if kind == "image" => format!("clip-{id}.{}", ext(&c.mime)),
            Some(c) => bare_name(&c.preview),
        };
        let size = c.as_ref().map_or(0, |c| c.byte_size.max(0) as u64);
        self.add(Transfer {
            id: id.clone(),
            outbound: true,
            name,
            kind: kind.into(),
            device_id: device_id.into(),
            device_name: device_name.into(),
            size,
            started: now,
            clip_id: Some(clip_id),
            moved: 0,
            chunks_moved: 0,
            status: Status::Waiting,
            failure: None,
            rate: None,
            session: None,
            content: None,
            got: Vec::new(),
            hash: String::new(),
            mime: c.map(|c| c.mime).unwrap_or_default(),
            next_chunk: None,
            deadline: None,
            done_at: None,
        });
        if size > MAX_FILE_SIZE {
            self.fail(&id, "Too large to send. Files can be up to 10 MB.", None);
        }
        id
    }

    /// Starts what waits, in order, while a slot is free; moves running sends along; times out
    /// silent phones; lets finished rows go.
    pub fn poll(&mut self, db: &Db, session_for: &dyn Fn(&str) -> Option<SessionId>, now: i64) {
        // Offers, while a slot is free.
        let waiting: Vec<String> = self.order.iter().filter(|id| self.all.get(*id).is_some_and(|t| t.outbound && t.status == Status::Waiting)).cloned().collect();
        for id in waiting {
            if self.running() >= SLOTS {
                break;
            }
            self.offer(db, &id, session_for, now);
        }
        // Chunks of accepted sends.
        let sending: Vec<String> = self.all.values().filter(|t| t.outbound && t.status == Status::Running && t.next_chunk.is_some()).map(|t| t.id.clone()).collect();
        for id in sending {
            self.pump(&id, now);
        }
        // Silent phones.
        let late: Vec<(String, String, bool)> = self
            .all
            .values()
            .filter(|t| t.status == Status::Running && t.deadline.is_some_and(|d| now >= d))
            .map(|t| (t.id.clone(), t.device_name.clone(), t.outbound))
            .collect();
        for (id, name, outbound) in late {
            let why = if outbound { format!("{name} didn't answer") } else { format!("{name} stopped sending") };
            self.fail(&id, &why, None);
        }
        let gone: Vec<String> = self.all.values().filter(|t| t.done_at.is_some_and(|d| now - d >= DONE_LINGER_MS)).map(|t| t.id.clone()).collect();
        for id in gone {
            self.remove(&id);
        }
    }

    fn offer(&mut self, db: &Db, id: &str, session_for: &dyn Fn(&str) -> Option<SessionId>, now: i64) {
        let (device_id, clip_id) = {
            let t = &self.all[id];
            (t.device_id.clone(), t.clip_id.unwrap_or(-1))
        };
        let Some(sid) = session_for(&device_id) else { return self.requeue(id) };
        let Some(c) = store::sync_content(db, clip_id) else { return self.fail(id, "That clip is gone", None) };
        if c.content.len() as u64 > MAX_FILE_SIZE {
            return self.fail(id, "Too large to send. Files can be up to 10 MB.", None);
        }
        let t = self.all.get_mut(id).unwrap();
        t.size = c.content.len() as u64;
        t.hash = hex::encode(Sha256::digest(&c.content));
        t.mime = c.mime;
        t.content = Some(c.content);
        t.session = Some(sid);
        t.status = Status::Running;
        t.deadline = Some(now + ANSWER_MS);
        let offer = env(
            "FILE_OFFER",
            json!({"transfer_id": t.id, "name": t.name, "mime": t.mime, "kind": t.kind, "size": t.size, "hash": t.hash,
                   "chunk_count": chunk_count(t.size), "chunk_size": CHUNK_SIZE}),
        );
        self.effects.push(Effect::Send(sid, offer));
        self.changed = true;
    }

    fn pump(&mut self, id: &str, now: i64) {
        let Some(t) = self.all.get_mut(id) else { return };
        let (Some(content), Some(sid), Some(mut i)) = (t.content.as_ref(), t.session, t.next_chunk) else { return };
        let count = chunk_count(t.size);
        let mut sent = 0;
        let mut moved = 0u64;
        let mut chunks = Vec::new();
        while i < count && sent < CHUNKS_PER_POLL {
            let (from, to) = (i * CHUNK_SIZE, ((i + 1) * CHUNK_SIZE).min(content.len()));
            chunks.push(env("FILE_CHUNK", json!({"transfer_id": id, "chunk_index": i, "data": B64.encode(&content[from..to])})));
            moved += (to - from) as u64;
            i += 1;
            sent += 1;
        }
        t.next_chunk = Some(i);
        t.moved += moved;
        t.chunks_moved += sent as u64;
        if t.chunks_moved >= 2 {
            let ms = (now - t.started).max(1) as u64;
            t.rate = Some(t.moved * 1000 / ms);
        }
        let finished = i >= count;
        for c in chunks {
            self.effects.push(Effect::Send(sid, c));
        }
        if finished {
            self.effects.push(Effect::Send(sid, env("FILE_DONE", json!({"transfer_id": id, "ok": true}))));
            self.done(id, now);
        }
        self.changed = true;
    }

    /// An outbound file whose phone went: back to its outbox, and the row goes.
    fn requeue(&mut self, id: &str) {
        if let Some(t) = self.all.get(id)
            && let Some(clip_id) = t.clip_id
        {
            self.effects.push(Effect::Requeue { device_id: t.device_id.clone(), clip_id });
        }
        self.remove(id);
    }

    /// FILE_* from a phone that said HELLO.
    pub fn handle(&mut self, db: &Db, sid: SessionId, device_id: &str, device_name: &str, e: &Envelope, now: i64) {
        let Some(id) = e.str("transfer_id").map(str::to_string) else { return };
        let ours = |t: &Transfer| t.session == Some(sid);
        match e.kind.as_str() {
            "FILE_ACCEPT" => {
                let Some(t) = self.all.get_mut(&id).filter(|t| t.outbound && ours(t) && t.status == Status::Running) else { return };
                let start = e.payload.get("start_chunk").and_then(|v| v.as_f64()).unwrap_or(0.0).max(0.0) as usize;
                t.next_chunk = Some(start.min(chunk_count(t.size)));
                t.deadline = None;
                self.changed = true;
            }
            "FILE_CANCEL" => {
                let Some(t) = self.all.get(&id).filter(|t| ours(t)) else { return };
                let why = if e.str("reason") == Some("too_large") {
                    "Too large for the phone. Files can be up to 10 MB.".to_string()
                } else {
                    format!("Cancelled on {}", t.device_name)
                };
                self.fail(&id, &why, None);
            }
            "FILE_OFFER" => self.offered(sid, device_id, device_name, &id, &e.payload, now),
            "FILE_CHUNK" => {
                let Some(t) = self.all.get(&id).filter(|t| !t.outbound && ours(t) && t.status == Status::Running) else { return };
                let name = t.device_name.clone();
                let count = t.got.len();
                let index = e.payload.get("chunk_index").and_then(|v| v.as_f64()).map(|v| v as i64);
                let data = e.str("data").and_then(|d| B64.decode(d).ok());
                let (Some(i), Some(bytes)) = (index.filter(|i| *i >= 0 && (*i as usize) < count), data) else {
                    return self.fail(&id, &format!("{name} sent a broken file"), Some("invalid"));
                };
                let i = i as usize;
                let t = self.all.get_mut(&id).unwrap();
                let at = i * CHUNK_SIZE;
                let want = CHUNK_SIZE.min(t.size as usize - at);
                if bytes.len() != want {
                    return self.fail(&id, "It arrived damaged", Some("invalid"));
                }
                let buf = t.content.as_mut().unwrap();
                buf[at..at + want].copy_from_slice(&bytes);
                if !t.got[i] {
                    t.got[i] = true;
                    t.moved += want as u64;
                    t.chunks_moved += 1;
                    if t.chunks_moved >= 2 {
                        t.rate = Some(t.moved * 1000 / (now - t.started).max(1) as u64);
                    }
                }
                t.deadline = Some(now + ANSWER_MS);
                self.changed = true;
            }
            "FILE_DONE" => {
                if self.all.get(&id).is_some_and(|t| !t.outbound && ours(t) && t.status == Status::Running) {
                    self.store(db, &id, now);
                }
            }
            _ => {}
        }
    }

    /// An offer is checked before anything is kept.
    fn offered(&mut self, sid: SessionId, device_id: &str, device_name: &str, id: &str, p: &Map<String, Value>, now: i64) {
        if let Some(existing) = self.all.get(id) {
            // The same id again while it's moving: refused, the first untouched; one that's over
            // makes way.
            if matches!(existing.status, Status::Running | Status::Waiting) {
                self.effects.push(Effect::Send(sid, env("FILE_CANCEL", json!({"transfer_id": id, "reason": "invalid"}))));
                return;
            }
            self.remove(id);
        }
        let num = |k: &str| p.get(k).and_then(|v| v.as_f64());
        let size = num("size").unwrap_or(-1.0);
        let count = num("chunk_count").unwrap_or(-1.0);
        let cs = num("chunk_size").unwrap_or(CHUNK_SIZE as f64);
        let kind = p.get("kind").and_then(|v| v.as_str()).unwrap_or("file").to_string();
        let hash = p.get("hash").and_then(|v| v.as_str()).unwrap_or("").to_string();
        let mut t = Transfer {
            id: id.into(),
            outbound: false,
            name: bare_name(p.get("name").and_then(|v| v.as_str()).unwrap_or("file")),
            kind: kind.clone(),
            device_id: device_id.into(),
            device_name: device_name.into(),
            size: size.max(0.0) as u64,
            started: now,
            clip_id: None,
            moved: 0,
            chunks_moved: 0,
            status: Status::Running,
            failure: None,
            rate: None,
            session: Some(sid),
            content: None,
            got: Vec::new(),
            hash: hash.clone(),
            mime: p.get("mime").and_then(|v| v.as_str()).unwrap_or("application/octet-stream").into(),
            next_chunk: None,
            deadline: Some(now + ANSWER_MS),
            done_at: None,
        };
        let refuse = |this: &mut Transfers, mut t: Transfer, why: String, reason: &str| {
            t.status = Status::Failed;
            t.failure = Some(why);
            t.deadline = None;
            this.add(t);
            this.effects.push(Effect::Send(sid, env("FILE_CANCEL", json!({"transfer_id": id, "reason": reason}))));
        };
        if size > MAX_FILE_SIZE as f64 {
            return refuse(self, t, format!("{device_name} tried to send a file over 10 MB"), "too_large");
        }
        let hash_ok = hash.len() == 64 && hash.chars().all(|c| c.is_ascii_hexdigit() && !c.is_ascii_uppercase());
        if size <= 0.0 || cs != CHUNK_SIZE as f64 || count != (size / CHUNK_SIZE as f64).ceil() || !(kind == "image" || kind == "file") || !hash_ok {
            return refuse(self, t, format!("{device_name} sent a broken file"), "invalid");
        }
        t.content = Some(vec![0; t.size as usize]);
        t.got = vec![false; count as usize];
        self.add(t);
        self.effects.push(Effect::Send(sid, env("FILE_ACCEPT", json!({"transfer_id": id, "start_chunk": 0}))));
    }

    /// Checked whole, then kept: an image or file clip from that phone, with a thumbnail; content
    /// already there is bumped to the top.
    fn store(&mut self, db: &Db, id: &str, now: i64) {
        let t = &self.all[id];
        let bytes = t.content.as_ref().unwrap();
        if !t.got.iter().all(|g| *g) || hex::encode(Sha256::digest(bytes)) != t.hash {
            return self.fail(id, "It arrived damaged", None);
        }
        let kind = if t.kind == "image" { ContentType::Image } else { ContentType::File };
        let r = db.insert_clip(kind, bytes, &t.mime, &t.name, Some(&format!("from {}", t.device_name)), now, Some(&t.device_id), Some(&t.device_name));
        if let Ok(r) = r {
            if !r.was_new {
                let _ = db.bump_clip(r.id, now);
            }
            if kind == ContentType::Image
                && let Some(png) = make_thumbnail(bytes)
            {
                let _ = db.set_thumbnail(r.id, &png);
            }
            self.effects.push(Effect::Stored(r.id));
        }
        self.done(id, now);
    }

    /// × on a row: tells the phone, and the row goes.
    pub fn cancel(&mut self, id: &str) {
        let Some(t) = self.all.get(id) else { return };
        if t.status == Status::Running
            && let Some(sid) = t.session
        {
            self.effects.push(Effect::Send(sid, env("FILE_CANCEL", json!({"transfer_id": id, "reason": "user_cancelled"}))));
        }
        self.remove(id);
    }

    /// Retry on a failed send: again, or into the outbox while the phone's away.
    pub fn retry(&mut self, db: &Db, id: &str, connected: bool, now: i64) {
        let Some(t) = self.all.get(id).filter(|t| t.outbound && t.status == Status::Failed) else { return };
        let (device_id, device_name, clip_id) = (t.device_id.clone(), t.device_name.clone(), t.clip_id);
        self.remove(id);
        let Some(clip_id) = clip_id else { return };
        if connected {
            self.send(db, clip_id, &device_id, &device_name, now);
        } else {
            self.effects.push(Effect::Requeue { device_id, clip_id });
        }
    }

    /// A phone's session ended: a file going out goes back to the outbox, one coming in failed
    /// (the phone offers it again).
    pub fn session_closed(&mut self, sid: SessionId) {
        let hit: Vec<(String, bool, String)> = self
            .all
            .values()
            .filter(|t| t.session == Some(sid) && t.status == Status::Running)
            .map(|t| (t.id.clone(), t.outbound && t.clip_id.is_some(), t.device_name.clone()))
            .collect();
        for (id, out, name) in hit {
            if out {
                self.requeue(&id);
            } else {
                self.fail(&id, &format!("{name} disconnected"), None);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sends(effects: &[Effect]) -> Vec<(&str, &Envelope)> {
        effects.iter().filter_map(|e| if let Effect::Send(_, env) = e { Some((env.kind.as_str(), env)) } else { None }).collect()
    }

    #[test]
    fn a_file_goes_out_in_chunks() {
        let db = Db::open_in_memory().unwrap();
        let content: Vec<u8> = (0..(CHUNK_SIZE * 2 + 10)).map(|i| i as u8).collect();
        let c = db.insert_clip(ContentType::File, &content, "application/pdf", "C:\\docs\\a.pdf", None, 0, None, None).unwrap();
        let mut t = Transfers::default();
        let id = t.send(&db, c.id, "p1", "Pixel", 0);
        t.poll(&db, &|_| Some(7), 0);
        let fx = t.take_effects();
        let offer = sends(&fx)[0].1;
        assert_eq!((offer.kind.as_str(), offer.str("name"), offer.payload["chunk_count"].as_u64()), ("FILE_OFFER", Some("a.pdf"), Some(3)));
        let accept = Envelope::new("file_transfer", "FILE_ACCEPT", json!({"transfer_id": id, "start_chunk": 0}));
        t.handle(&db, 7, "p1", "Pixel", &accept, 10);
        t.poll(&db, &|_| Some(7), 20);
        let fx = t.take_effects();
        let kinds: Vec<&str> = sends(&fx).iter().map(|(k, _)| *k).collect();
        assert_eq!(kinds, ["FILE_CHUNK", "FILE_CHUNK", "FILE_CHUNK", "FILE_DONE"]);
        let sent: Vec<u8> = sends(&fx).iter().filter(|(k, _)| *k == "FILE_CHUNK").flat_map(|(_, e)| B64.decode(e.str("data").unwrap()).unwrap()).collect();
        assert_eq!(sent, content);
        assert_eq!(t.rows()[0].status, Status::Done);
        t.poll(&db, &|_| Some(7), 20 + DONE_LINGER_MS);
        assert!(t.rows().is_empty());
    }

    #[test]
    fn a_file_comes_in_checked() {
        let db = Db::open_in_memory().unwrap();
        let mut t = Transfers::default();
        let content = vec![42u8; CHUNK_SIZE + 5];
        let hash = hex::encode(Sha256::digest(&content));
        let offer = Envelope::new(
            "file_transfer",
            "FILE_OFFER",
            json!({"transfer_id": "x1", "name": "../../evil/photo.jpg", "mime": "image/jpeg", "kind": "file", "size": content.len(), "hash": hash, "chunk_count": 2, "chunk_size": CHUNK_SIZE}),
        );
        t.handle(&db, 3, "p1", "Pixel", &offer, 0);
        assert_eq!(sends(&t.take_effects())[0].0, "FILE_ACCEPT");
        for (i, part) in content.chunks(CHUNK_SIZE).enumerate() {
            t.handle(&db, 3, "p1", "Pixel", &Envelope::new("file_transfer", "FILE_CHUNK", json!({"transfer_id": "x1", "chunk_index": i, "data": B64.encode(part)})), 1);
        }
        t.handle(&db, 3, "p1", "Pixel", &Envelope::new("file_transfer", "FILE_DONE", json!({"transfer_id": "x1", "ok": true})), 2);
        let fx = t.take_effects();
        let Some(Effect::Stored(id)) = fx.last() else { panic!("not stored: {fx:?}") };
        let c = db.summary_of(*id).unwrap().unwrap();
        assert_eq!((c.content_type, c.preview.as_str(), c.source_device_name.as_deref()), (ContentType::File, "photo.jpg", Some("Pixel")));
    }

    #[test]
    fn bad_offers_and_damage_are_refused() {
        let db = Db::open_in_memory().unwrap();
        let mut t = Transfers::default();
        let big = Envelope::new("file_transfer", "FILE_OFFER", json!({"transfer_id": "b", "name": "x", "kind": "file", "size": MAX_FILE_SIZE + 1, "hash": "0".repeat(64), "chunk_count": 1, "chunk_size": CHUNK_SIZE}));
        t.handle(&db, 1, "p", "Pixel", &big, 0);
        assert_eq!(sends(&t.take_effects())[0].1.str("reason"), Some("too_large"));
        let wrong = Envelope::new("file_transfer", "FILE_OFFER", json!({"transfer_id": "w", "name": "x", "kind": "file", "size": 10, "hash": "0".repeat(64), "chunk_count": 5, "chunk_size": CHUNK_SIZE}));
        t.handle(&db, 1, "p", "Pixel", &wrong, 0);
        assert_eq!(sends(&t.take_effects())[0].1.str("reason"), Some("invalid"));
        // Right shape, wrong bytes: it arrives damaged and nothing is kept.
        let ok = Envelope::new("file_transfer", "FILE_OFFER", json!({"transfer_id": "d", "name": "x", "kind": "file", "size": 3, "hash": "0".repeat(64), "chunk_count": 1, "chunk_size": CHUNK_SIZE}));
        t.handle(&db, 1, "p", "Pixel", &ok, 0);
        t.handle(&db, 1, "p", "Pixel", &Envelope::new("file_transfer", "FILE_CHUNK", json!({"transfer_id": "d", "chunk_index": 0, "data": B64.encode(b"abc")})), 0);
        t.handle(&db, 1, "p", "Pixel", &Envelope::new("file_transfer", "FILE_DONE", json!({"transfer_id": "d", "ok": true})), 0);
        assert!(t.rows().iter().any(|r| r.failure.as_deref() == Some("It arrived damaged")));
        assert_eq!(db.counts().unwrap().all, 0);
    }

    #[test]
    fn a_phone_that_goes_requeues_the_send() {
        let db = Db::open_in_memory().unwrap();
        let c = db.insert_clip(ContentType::File, b"abc", "text/csv", "a.csv", None, 0, None, None).unwrap();
        let mut t = Transfers::default();
        t.send(&db, c.id, "p1", "Pixel", 0);
        t.poll(&db, &|_| Some(9), 0);
        t.take_effects();
        t.session_closed(9);
        assert_eq!(t.take_effects(), vec![Effect::Requeue { device_id: "p1".into(), clip_id: c.id }]);
        assert!(t.rows().is_empty());
    }
}
