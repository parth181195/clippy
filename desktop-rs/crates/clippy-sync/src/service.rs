//! The desktop side of sync: pairing, HELLO and its refusals, unpairing, the backfill, auto-sync,
//! Send to phone, the outbox, and the server's lifecycle. Port of 0.5's `sync/sync_service.dart`.
//! It runs only while a phone is paired or a code waits, so with no phone it adds nothing. The UI
//! thread owns it and calls `poll` often; the server's threads talk to it over a channel.

use std::collections::{HashMap, HashSet};
use std::net::{IpAddr, Ipv4Addr, UdpSocket};
use std::sync::mpsc::{Receiver, Sender, channel};
use std::sync::{Arc, Mutex};

use base64::Engine;
use base64::engine::general_purpose::STANDARD as B64;
use clippy_core::db::Db;
use clippy_core::model::ClipDto;
use serde_json::json;

use crate::advertiser::Advertiser;
use crate::server::{Candidate, Event, KeySource, Limits, Outgoing, Server, SessionId};
use crate::store::{self, PairedDevice};
use crate::transfers::{Effect, Row, Transfers};
use crate::wire::{Envelope, HELLO_SKEW_MS, INLINE_LIMIT, PAIRING_TTL_MS, PairingPayload, SYNC_PORT, random_bytes, short_code};

/// How long an explicit send waits before it counts as sent: two ping rounds.
const IN_FLIGHT_MS: i64 = 20_000;
/// How often a port taken at launch is tried again.
const PORT_RETRY_MS: i64 = 30_000;

/// What the person chose that sync reads, given at each call.
#[derive(Clone, Debug)]
pub struct Policy {
    pub auto_sync_outgoing: bool,
    pub auto_sync_incoming: bool,
    /// THEME: the resolved mode (dark, light or oled) and the accent's hex, None for Bone.
    pub theme_mode: String,
    pub accent: Option<String>,
}

/// Where pairing stands (the Pair view).
#[derive(Clone, Debug, PartialEq)]
pub enum PairingState {
    Waiting { qr_json: String, short_code: String, expires_at: i64, host: String, host_name: String },
    Expired,
    Failed(String),
    Paired(PairedDevice),
}

/// A paired phone as Devices and the caption show it.
#[derive(Clone, Debug)]
pub struct PhoneStatus {
    pub device: PairedDevice,
    pub connected: bool,
    pub last_activity: Option<i64>,
    pub waiting: i64,
    /// Why its last HELLO was refused, in the person's words.
    pub problem: Option<String>,
    pub not_responding: bool,
}

/// What Send did (the toast says it).
#[derive(Clone, Debug, PartialEq)]
pub enum SendResult {
    Sent(String),
    Queued(String),
    /// An image or file on its way.
    Transferring(String),
    Refused(String),
}

/// What the desktop can know about one clip and the phone: phones acknowledge only HELLO, so
/// "sent", never "delivered".
#[derive(Clone, Debug, PartialEq)]
pub enum Delivery {
    Sending(String),
    SentTo(String, i64),
    WaitingFor(String),
    NotDelivered(String, String),
    NeverSyncs,
    TooBigToAutoSync,
}

/// What the UI should know after a poll.
#[derive(Clone, Debug, PartialEq)]
pub enum Notice {
    /// A clip came from a phone: the panel re-lists.
    RemoteClip(i64),
}

struct Session {
    queue: Sender<Outgoing>,
    keyed_by: KeySource,
    key_device_id: Option<String>,
    device_id: Option<String>,
    name: Option<String>,
}

impl Session {
    fn send(&self, e: Envelope) {
        let _ = self.queue.send(Outgoing::Send(e));
    }
    fn close(&self, code: u16) {
        let _ = self.queue.send(Outgoing::Close(code));
    }
}

struct InFlight {
    clip_id: i64,
    created_at: i64,
    sent_at: i64,
    phone: String,
}

struct Pending {
    psk: [u8; 32],
    qr_id: String,
    ts: i64,
}

pub struct SyncService {
    db: Arc<Mutex<Db>>,
    version: String,
    bind: IpAddr,
    pub port: u16,
    /// A test-only address for the QR.
    pub host_override: Option<String>,
    server: Option<Server>,
    events_tx: Sender<Event>,
    events_rx: Receiver<Event>,
    candidates: Arc<Mutex<Vec<Candidate>>>,
    sessions: HashMap<SessionId, Session>,
    /// Each phone's session: the last one to say HELLO.
    current: HashMap<String, SessionId>,
    pending: Option<Pending>,
    consumed: HashSet<String>,
    pairing: Option<PairingState>,
    /// HELLO nonces seen in the last 10 min, so a recorded HELLO can't be replayed.
    nonces: HashMap<String, i64>,
    problems: HashMap<String, String>,
    activity: HashMap<String, i64>,
    delivery: HashMap<i64, Delivery>,
    in_flight: HashMap<SessionId, Vec<InFlight>>,
    not_responding: HashSet<String>,
    /// Another program had the port when the server started.
    pub port_in_use: bool,
    last_port_try: i64,
    /// Something the UI shows changed since it last asked.
    pub changed: bool,
    /// Files and images on their way.
    transfers: Transfers,
    /// mDNS, while the server listens. Tests turn it off.
    pub advertise: bool,
    advertiser: Advertiser,
    was_discoverable: bool,
}

/// What the phone calls this computer.
fn this_computer() -> String {
    #[cfg(target_os = "linux")]
    let name = std::fs::read_to_string("/proc/sys/kernel/hostname").map(|n| n.trim().to_string());
    #[cfg(not(target_os = "linux"))]
    let name = std::env::var("COMPUTERNAME").or_else(|_| std::env::var("HOSTNAME"));
    name.ok().filter(|n| !n.is_empty()).unwrap_or_else(|| "Clippy".into())
}

impl SyncService {
    pub fn new(db: Arc<Mutex<Db>>, version: &str) -> SyncService {
        let (events_tx, events_rx) = channel();
        SyncService {
            db,
            version: version.into(),
            bind: IpAddr::V4(Ipv4Addr::UNSPECIFIED),
            port: SYNC_PORT,
            host_override: None,
            server: None,
            events_tx,
            events_rx,
            candidates: Arc::default(),
            sessions: HashMap::new(),
            current: HashMap::new(),
            pending: None,
            consumed: HashSet::new(),
            pairing: None,
            nonces: HashMap::new(),
            problems: HashMap::new(),
            activity: HashMap::new(),
            delivery: HashMap::new(),
            in_flight: HashMap::new(),
            not_responding: HashSet::new(),
            port_in_use: false,
            last_port_try: 0,
            changed: false,
            transfers: Transfers::default(),
            advertise: true,
            advertiser: Advertiser::default(),
            was_discoverable: false,
        }
    }

    /// For tests: listen on loopback, any port.
    pub fn bind_to(&mut self, address: IpAddr, port: u16) {
        self.bind = address;
        self.port = port;
    }

    pub fn version(&self) -> &str {
        &self.version
    }

    fn devices(&self) -> Vec<PairedDevice> {
        store::paired_devices(&self.db.lock().unwrap())
    }

    pub fn listening(&self) -> bool {
        self.server.is_some()
    }

    pub fn pairing(&self) -> Option<&PairingState> {
        self.pairing.as_ref()
    }

    pub fn delivery_of(&self, clip_id: i64) -> Option<&Delivery> {
        self.delivery.get(&clip_id)
    }

    fn label_of(&self, device_id: &str) -> String {
        self.devices().into_iter().find(|d| d.device_id == device_id).map_or("your phone".into(), |d| d.label())
    }

    fn refresh_candidates(&self, now: i64) {
        let mut c = Vec::new();
        if let Some(p) = &self.pending
            && now - p.ts <= PAIRING_TTL_MS
            && !self.consumed.contains(&p.qr_id)
        {
            c.push(Candidate { psk: p.psk, source: KeySource::Pending, device_id: None });
        }
        for d in self.devices() {
            if let Ok(psk) = <[u8; 32]>::try_from(d.psk.as_slice()) {
                c.push(Candidate { psk, source: KeySource::Paired, device_id: Some(d.device_id) });
            }
        }
        *self.candidates.lock().unwrap() = c;
    }

    fn bring_up(&mut self, now: i64) -> std::io::Result<()> {
        if self.server.is_some() {
            return Ok(());
        }
        self.refresh_candidates(now);
        let server = Server::start(self.bind, self.port, self.candidates.clone(), self.events_tx.clone(), Limits::default())?;
        self.port = server.port;
        self.server = Some(server);
        // Named after the first paired phone, as v0.4.2 and 0.5 do.
        if self.advertise {
            let primary = self.devices().into_iter().next();
            let (name, id) = primary.map_or(("clippy-desktop".to_string(), "clippy-desktop".to_string()), |d| (d.name, d.device_id));
            self.advertiser.start(&name, &id, self.port, &self.version.clone());
        }
        self.changed = true;
        Ok(())
    }

    /// Phones can find this computer by mDNS.
    pub fn discoverable(&self) -> bool {
        self.advertiser.active()
    }

    fn stop_server(&mut self) {
        self.advertiser.stop();
        self.server = None;
        for s in self.sessions.values() {
            s.close(1001);
        }
        self.changed = true;
    }

    /// At launch: the outbox's old entries go, and with a phone paired the server listens. A
    /// taken port is said and tried again every 30 s.
    pub fn start(&mut self, now: i64) {
        store::purge_outbox(&self.db.lock().unwrap(), now);
        if self.devices().is_empty() {
            return;
        }
        self.port_in_use = self.bring_up(now).is_err();
        self.last_port_try = now;
        self.changed = true;
    }

    pub fn stop(&mut self, now: i64) {
        {
            let db = self.db.lock().unwrap();
            for id in self.current.keys() {
                store::mark_seen(&db, id, now, None, None);
            }
        }
        self.current.clear();
        self.in_flight.clear();
        self.stop_server();
    }

    /// The address phones reach this computer at.
    pub fn lan_address(&self) -> Option<String> {
        if let Some(h) = &self.host_override {
            return Some(h.clone());
        }
        // The default route's source address: connecting a UDP socket sends nothing.
        let routed = UdpSocket::bind("0.0.0.0:0").and_then(|s| s.connect("192.0.2.1:9").map(|_| s)).and_then(|s| s.local_addr()).ok().map(|a| a.ip().to_string());
        let ifs: Vec<(String, String)> = if_addrs::get_if_addrs()
            .unwrap_or_default()
            .into_iter()
            .filter(|i| i.ip().is_ipv4())
            .map(|i| (i.name.clone(), i.ip().to_string()))
            .collect();
        let default_iface = routed.as_ref().and_then(|ip| ifs.iter().find(|(_, a)| a == ip).map(|(n, _)| n.clone()));
        crate::wire::pick_lan_address(&ifs, default_iface.as_deref())
    }

    /// A fresh code: the QR carries this desktop's identity, a new PSK and qr_id, and the LAN
    /// address.
    pub fn begin_pairing(&mut self, now: i64) {
        let Some(host) = self.lan_address() else {
            self.pairing = Some(PairingState::Failed("Connect to Wi-Fi or Ethernet first".into()));
            self.changed = true;
            return;
        };
        if self.bring_up(now).is_err() {
            self.port_in_use = true;
            self.pairing = Some(PairingState::Failed(format!("Port {} is in use by another program", self.port)));
            self.changed = true;
            return;
        }
        self.port_in_use = false;
        let Ok(id) = store::device_identity(&self.db.lock().unwrap()) else {
            self.pairing = Some(PairingState::Failed("This computer's identity couldn't be made".into()));
            return;
        };
        let psk: [u8; 32] = random_bytes();
        let qr_id = hex::encode(random_bytes::<16>());
        let host_name = this_computer();
        let qr_json = PairingPayload { device_id: &id.device_id, name: &host_name, host: &host, port: self.port, psk: &psk, pubkey: &id.public_key, ts: now, qr_id: &qr_id }.encode();
        self.pairing = Some(PairingState::Waiting { qr_json, short_code: short_code(&psk), expires_at: now + PAIRING_TTL_MS, host, host_name });
        self.pending = Some(Pending { psk, qr_id, ts: now });
        self.refresh_candidates(now);
        self.changed = true;
    }

    pub fn cancel_pairing(&mut self, now: i64) {
        self.pending = None;
        self.pairing = None;
        self.refresh_candidates(now);
        if self.devices().is_empty() {
            self.stop_server();
        }
        self.changed = true;
    }

    /// The phones as the panel shows them.
    pub fn phones(&self) -> Vec<PhoneStatus> {
        self.devices()
            .into_iter()
            .map(|d| PhoneStatus {
                connected: self.current.contains_key(&d.device_id),
                last_activity: self.activity.get(&d.device_id).copied(),
                waiting: self.waiting_for(&d),
                problem: self.problems.get(&d.device_id).cloned(),
                not_responding: self.not_responding.contains(&d.device_id),
                device: d,
            })
            .collect()
    }

    /// Its outbox, plus what the next backfill will carry (at most 50).
    fn waiting_for(&self, d: &PairedDevice) -> i64 {
        let db = self.db.lock().unwrap();
        let queued = store::outbox_count(&db, &d.device_id);
        if self.current.contains_key(&d.device_id) {
            return queued;
        }
        queued + store::backfill_ids(&db, 50, Some(d.last_seen)).len() as i64
    }

    fn touch(&mut self, device_id: &str, now: i64) {
        self.activity.insert(device_id.to_string(), now);
    }

    fn theme(policy: &Policy) -> Envelope {
        Envelope::new("core", "THEME", json!({"mode": policy.theme_mode, "accent": policy.accent}))
    }

    /// When the resolved theme or accent changes.
    pub fn push_theme(&self, policy: &Policy) {
        for sid in self.current.values() {
            if let Some(s) = self.sessions.get(sid) {
                s.send(Self::theme(policy));
            }
        }
    }

    /// Takes in what the server's threads said, settles sends past their window, expires the
    /// code, and retries a taken port.
    pub fn poll(&mut self, now: i64, policy: &Policy) -> Vec<Notice> {
        if self.was_discoverable != self.discoverable() {
            self.was_discoverable = self.discoverable();
            self.changed = true;
        }
        let mut notices = Vec::new();
        while let Ok(ev) = self.events_rx.try_recv() {
            self.changed = true;
            match ev {
                Event::Keyed { session, source, key_device_id, queue, .. } => {
                    self.sessions.insert(session, Session { queue, keyed_by: source, key_device_id, device_id: None, name: None });
                }
                Event::Envelope { session, envelope } => self.on_envelope(session, envelope, now, policy, &mut notices),
                Event::Closed { session, peer_closed } => self.session_closed(session, peer_closed, now),
            }
        }
        // Files: offers, chunks, silent phones.
        {
            let db = self.db.clone();
            let db = db.lock().unwrap();
            let current = &self.current;
            self.transfers.poll(&db, &|d| current.get(d).copied(), now);
        }
        self.apply_transfers(now, &mut notices);
        // Sends past their window count as sent.
        for list in self.in_flight.values_mut() {
            list.retain(|p| {
                if now - p.sent_at < IN_FLIGHT_MS {
                    return true;
                }
                if matches!(self.delivery.get(&p.clip_id), Some(Delivery::Sending(_))) {
                    self.delivery.insert(p.clip_id, Delivery::SentTo(p.phone.clone(), now));
                    self.changed = true;
                }
                false
            });
        }
        // The code expires.
        if let Some(p) = &self.pending
            && now - p.ts > PAIRING_TTL_MS
        {
            self.pending = None;
            if matches!(self.pairing, Some(PairingState::Waiting { .. })) {
                self.pairing = Some(PairingState::Expired);
            }
            self.refresh_candidates(now);
            if self.devices().is_empty() {
                self.stop_server();
            }
            self.changed = true;
        }
        // The old Clippy may still be quitting after an update.
        if self.port_in_use && self.server.is_none() && now - self.last_port_try >= PORT_RETRY_MS && !self.devices().is_empty() {
            self.last_port_try = now;
            if self.bring_up(now).is_ok() {
                self.port_in_use = false;
            }
        }
        self.nonces.retain(|_, until| *until >= now);
        notices
    }

    fn on_envelope(&mut self, sid: SessionId, e: Envelope, now: i64, policy: &Policy, notices: &mut Vec<Notice>) {
        if e.plugin == "core" && e.kind == "HELLO" {
            return self.hello(sid, e, now, policy);
        }
        let Some(id) = self.sessions.get(&sid).and_then(|s| s.device_id.clone()) else { return }; // nothing before HELLO
        self.touch(&id, now);
        match (e.plugin.as_str(), e.kind.as_str()) {
            // The session's phone, whatever `from` says.
            ("core", "UNPAIR") => {
                self.drop_device(&id);
                self.forget(&id, now);
            }
            ("core", "SYNC_REQUEST") => {
                self.backfill(sid, policy, now);
            }
            ("clipboard", "CLIP_NEW") => self.incoming(sid, &id, &e, now, policy, notices),
            ("file_transfer", _) => {
                // Received whatever auto-sync and incognito say: a sent file is deliberate.
                let name = self.sessions.get(&sid).and_then(|s| s.name.clone()).unwrap_or_else(|| "Your phone".into());
                let db = self.db.clone();
                self.transfers.handle(&db.lock().unwrap(), sid, &id, &name, &e, now);
                self.apply_transfers(now, notices);
            }
            _ => {}
        }
    }

    /// Carries out what the transfers asked for.
    fn apply_transfers(&mut self, now: i64, notices: &mut Vec<Notice>) {
        if std::mem::take(&mut self.transfers.changed) {
            self.changed = true;
        }
        for fx in self.transfers.take_effects() {
            match fx {
                Effect::Send(sid, e) => {
                    if let Some(s) = self.sessions.get(&sid) {
                        s.send(e);
                    }
                }
                Effect::Requeue { device_id, clip_id } => {
                    // A phone unpaired meanwhile gets no orphan outbox row.
                    if self.devices().iter().any(|d| d.device_id == device_id) {
                        store::enqueue_resend(&self.db.lock().unwrap(), &device_id, clip_id, now, None);
                        self.delivery.insert(clip_id, Delivery::WaitingFor(self.label_of(&device_id)));
                    }
                }
                Effect::Stored(id) => notices.push(Notice::RemoteClip(id)),
            }
            self.changed = true;
        }
    }

    /// The transfers as the pane shows them.
    pub fn transfer_rows(&self) -> Vec<Row> {
        self.transfers.rows()
    }

    pub fn cancel_transfer(&mut self, id: &str) {
        self.transfers.cancel(id);
        let mut n = Vec::new();
        self.apply_transfers(clippy_core::model::now_ms(), &mut n);
    }

    pub fn retry_transfer(&mut self, id: &str, now: i64) {
        let row = self.transfers.rows().into_iter().find(|r| r.id == id);
        let connected = row.is_some_and(|r| self.current.keys().any(|d| self.label_of(d) == r.device_name));
        let db = self.db.clone();
        self.transfers.retry(&db.lock().unwrap(), id, connected, now);
        let mut n = Vec::new();
        self.apply_transfers(now, &mut n);
    }

    fn refuse(&mut self, sid: SessionId, device_id: &str, reason: &str) {
        self.problems.insert(device_id.to_string(), reason.to_string());
        if let Some(s) = self.sessions.get(&sid) {
            s.close(1008);
        }
        self.changed = true;
    }

    fn hello(&mut self, sid: SessionId, e: Envelope, now: i64, policy: &Policy) {
        let Some(s) = self.sessions.get(&sid) else { return };
        let (keyed_by, key_id) = (s.keyed_by, s.key_device_id.clone());
        let device_id = e.str("device_id").filter(|v| !v.is_empty()).unwrap_or("phone").to_string();
        let name = e.str("name").filter(|v| !v.is_empty()).unwrap_or("phone").to_string();
        let b64 = |k: &str| e.str(k).filter(|v| !v.is_empty()).and_then(|v| B64.decode(v).ok());
        let pubkey = b64("pubkey");
        let os = e.str("os").map(str::to_string);
        let app_version = e.str("app_version").map(str::to_string);
        if keyed_by == KeySource::Pending {
            // Only a session opened with the code's key pairs; the QR's PSK is the proof.
            let Some(p) = self.pending.take().filter(|p| now - p.ts <= PAIRING_TTL_MS && !self.consumed.contains(&p.qr_id)) else {
                if let Some(s) = self.sessions.get(&sid) {
                    s.close(1008);
                }
                return;
            };
            self.consumed.insert(p.qr_id.clone());
            {
                let db = self.db.lock().unwrap();
                let key = pubkey.as_ref().filter(|k| k.len() == 32).cloned().unwrap_or_default();
                let _ = store::save_pairing(&db, &device_id, &name, &key, &p.psk, now, os.as_deref(), app_version.as_deref());
            }
            self.refresh_candidates(now);
            if let Some(phone) = self.devices().into_iter().find(|d| d.device_id == device_id) {
                self.pairing = Some(PairingState::Paired(phone));
            }
            return self.accept(sid, &e, &device_id, &name, now, policy);
        }
        // A phone already paired: its HELLO must name the phone its key is.
        let key_id = key_id.unwrap_or_default();
        let mut devices = self.devices();
        if device_id != key_id {
            let key_row = devices.iter().find(|d| d.device_id == key_id).cloned();
            // v0.4.2's legacy heal, only for a keyless row (v0.1's 'clippy-phone').
            let healed = key_row.as_ref().is_some_and(|r| r.pubkey.len() != 32) && store::heal_device_id(&self.db.lock().unwrap(), &key_id, &device_id);
            if healed {
                devices = self.devices();
                self.refresh_candidates(now);
            } else {
                let label = key_row.map_or("this".into(), |r| r.label());
                return self.refuse(sid, &key_id, &format!("Refused: a phone using {label}'s key called itself something else. Pair it again."));
            }
        }
        let Some(row) = devices.into_iter().find(|d| d.device_id == device_id) else {
            return self.refuse(sid, &device_id, "Refused: this phone isn't paired. Pair it again.");
        };
        if row.pubkey.len() == 32 {
            let (Some(sig), Some(nonce)) = (b64("signature"), e.str("nonce").filter(|n| !n.is_empty()).map(str::to_string)) else {
                return self.refuse(sid, &device_id, "Refused: the phone's key doesn't match. Pair it again.");
            };
            let skew = (now - e.ts).abs();
            if skew > HELLO_SKEW_MS {
                let min = (skew as f64 / 60_000.0).round() as i64;
                return self.refuse(sid, &device_id, &format!("Refused: {}'s clock is {min} min off", row.label()));
            }
            if !store::hello_signature_ok(&row.pubkey, &device_id, e.ts, &nonce, &sig) {
                return self.refuse(sid, &device_id, "Refused: the phone's key doesn't match. Pair it again.");
            }
            // A replay: closed quietly, without a "Refused" on the real phone's row.
            let key = format!("{device_id}|{nonce}");
            if self.nonces.contains_key(&key) {
                if let Some(s) = self.sessions.get(&sid) {
                    s.close(1008);
                }
                return;
            }
            self.nonces.insert(key, now + 2 * HELLO_SKEW_MS);
        } else if let Some(k) = pubkey.filter(|k| k.len() == 32) {
            store::set_pubkey(&self.db.lock().unwrap(), &device_id, &k); // a legacy row: signatures from now on
        }
        store::mark_seen(&self.db.lock().unwrap(), &device_id, now, os.as_deref(), app_version.as_deref());
        self.problems.remove(&device_id);
        self.accept(sid, &e, &device_id, &name, now, policy);
    }

    fn accept(&mut self, sid: SessionId, e: &Envelope, device_id: &str, name: &str, now: i64, policy: &Policy) {
        if let Some(s) = self.sessions.get_mut(&sid) {
            s.device_id = Some(device_id.into());
            s.name = Some(name.into());
        }
        let old = self.current.insert(device_id.into(), sid);
        self.touch(device_id, now);
        if let Some(s) = self.sessions.get(&sid) {
            s.send(Envelope::new("core", "ACK", json!({"ref_id": e.id})));
        }
        if let Some(old) = old.filter(|o| *o != sid) {
            self.supersede(old, device_id, now);
        }
        // After the ACK, in this order: THEME, the backfill to this phone only, then its outbox.
        self.not_responding.remove(device_id);
        if let Some(s) = self.sessions.get(&sid) {
            s.send(Self::theme(policy));
        }
        let carried = self.backfill(sid, policy, now);
        self.drain(device_id, &carried, now);
        self.changed = true;
    }

    /// The phone is back on a new socket before its old one timed out: what was in flight on the
    /// old one goes back to the outbox now, and the old socket closes.
    fn supersede(&mut self, old: SessionId, device_id: &str, now: i64) {
        let pending = self.in_flight.remove(&old).unwrap_or_default();
        {
            let db = self.db.lock().unwrap();
            for p in &pending {
                store::enqueue_resend(&db, device_id, p.clip_id, now, Some(p.created_at));
            }
        }
        for p in pending {
            self.delivery.insert(p.clip_id, Delivery::WaitingFor(p.phone));
        }
        self.transfers.session_closed(old);
        if let Some(s) = self.sessions.get(&old) {
            s.close(1001);
        }
    }

    /// The backfill; returns what it carried, so the drain doesn't send it twice.
    fn backfill(&mut self, sid: SessionId, policy: &Policy, now: i64) -> HashSet<i64> {
        let mut sent = HashSet::new();
        if !policy.auto_sync_outgoing {
            return sent;
        }
        let Some(s) = self.sessions.get(&sid) else { return sent };
        {
            let db = self.db.lock().unwrap();
            for id in store::backfill_ids(&db, 50, None) {
                if let Some(c) = store::sync_content(&db, id) {
                    s.send(store::clip_new(&c, false));
                    sent.insert(id);
                }
            }
        }
        if let Some(id) = self.sessions.get(&sid).and_then(|s| s.device_id.clone()) {
            self.touch(&id, now);
        }
        sent
    }

    /// A new local capture: every connected phone, inlined up to 4 KB, never a masked clip.
    pub fn on_local_clip(&mut self, id: i64, policy: &Policy, now: i64) {
        self.changed = true;
        let summary = self.db.lock().unwrap().summary_of(id).ok().flatten();
        let Some(summary) = summary else { return };
        if !policy.auto_sync_outgoing || !store::text_shaped(summary.content_type) {
            return;
        }
        if !store::syncable(&self.db.lock().unwrap(), &summary) {
            self.delivery.insert(id, Delivery::NeverSyncs);
            return;
        }
        let Some(c) = store::sync_content(&self.db.lock().unwrap(), id) else { return };
        let big = c.content.len() > INLINE_LIMIT;
        if big {
            self.delivery.insert(id, Delivery::TooBigToAutoSync);
        }
        let phones: Vec<(String, SessionId)> = self.current.iter().map(|(d, s)| (d.clone(), *s)).collect();
        if phones.is_empty() {
            return;
        }
        let e = store::clip_new(&c, false);
        for (device, sid) in &phones {
            if let Some(s) = self.sessions.get(sid) {
                s.send(e.clone());
            }
            self.touch(device, now);
        }
        if !big {
            self.delivery.insert(id, Delivery::SentTo(self.label_of(&phones[0].0), now));
        }
    }

    fn incoming(&mut self, sid: SessionId, device_id: &str, e: &Envelope, now: i64, policy: &Policy, notices: &mut Vec<Notice>) {
        if !policy.auto_sync_incoming {
            return;
        }
        let Some((kind, mime, content, preview)) = store::incoming_clip(e) else { return };
        // The session's phone, whatever `from` says: a paired phone can't label its clips as another.
        let name = self.sessions.get(&sid).and_then(|s| s.name.clone()).unwrap_or_else(|| "phone".into());
        // Stored whatever incognito says: the phone's deliberate copy.
        let r = self.db.lock().unwrap().insert_clip(kind, &content, &mime, &preview, Some(&format!("from {name}")), now, Some(device_id), Some(&name));
        if let Ok(r) = r
            && r.was_new
        {
            notices.push(Notice::RemoteClip(r.id));
        }
    }

    /// The phone Send goes to: the most recently active connected one, else the most recently
    /// seen.
    pub fn default_target(&self) -> Option<String> {
        let phones = self.devices();
        let act = |id: &str| self.activity.get(id).copied().unwrap_or(0);
        let mut live: Vec<&PairedDevice> = phones.iter().filter(|d| self.current.contains_key(&d.device_id)).collect();
        live.sort_by_key(|d| std::cmp::Reverse(act(&d.device_id)));
        if let Some(d) = live.first() {
            return Some(d.device_id.clone());
        }
        phones.iter().max_by_key(|d| d.last_seen).map(|d| d.device_id.clone())
    }

    fn masked_or_secret(&self, c: &ClipDto) -> bool {
        store::text_shaped(c.content_type) && !store::syncable(&self.db.lock().unwrap(), c)
    }

    /// Send to phone: a text-shaped clip in full to one phone, or into its outbox while it's away.
    /// Masked clips never.
    pub fn send(&mut self, clip_id: i64, device_id: Option<&str>, now: i64) -> SendResult {
        let summary = self.db.lock().unwrap().summary_of(clip_id).ok().flatten();
        let Some(summary) = summary else { return SendResult::Refused("That clip is gone".into()) };
        if self.masked_or_secret(&summary) {
            return SendResult::Refused("Hidden clips never sync to your phone".into());
        }
        let Some(target) = device_id.map(str::to_string).or_else(|| self.default_target()) else {
            return SendResult::Refused("No phone paired".into());
        };
        let name = self.label_of(&target);
        if !store::text_shaped(summary.content_type) {
            // An image or file: a transfer to that phone only, or its outbox while it's away.
            if !self.current.contains_key(&target) {
                store::enqueue_resend(&self.db.lock().unwrap(), &target, clip_id, now, None);
                self.delivery.insert(clip_id, Delivery::WaitingFor(name.clone()));
                self.changed = true;
                return SendResult::Queued(name);
            }
            let db = self.db.clone();
            self.transfers.send(&db.lock().unwrap(), clip_id, &target, &name, now);
            self.changed = true;
            return SendResult::Transferring(name);
        }
        let Some(&sid) = self.current.get(&target) else {
            store::enqueue_resend(&self.db.lock().unwrap(), &target, clip_id, now, None);
            self.delivery.insert(clip_id, Delivery::WaitingFor(name.clone()));
            self.changed = true;
            return SendResult::Queued(name);
        };
        self.send_live(sid, &target, clip_id, now, now, &name, false);
        SendResult::Sent(name)
    }

    fn send_live(&mut self, sid: SessionId, device_id: &str, clip_id: i64, created_at: i64, now: i64, name: &str, already_sent: bool) -> bool {
        let Some(c) = store::sync_content(&self.db.lock().unwrap(), clip_id) else { return false };
        if !already_sent && let Some(s) = self.sessions.get(&sid) {
            s.send(store::clip_new(&c, true));
        }
        self.in_flight.entry(sid).or_default().push(InFlight { clip_id, created_at, sent_at: now, phone: name.into() });
        self.delivery.insert(clip_id, Delivery::Sending(name.into()));
        self.touch(device_id, now);
        self.changed = true;
        true
    }

    /// A phone's outbox, FIFO. What the backfill just carried isn't sent again, only watched.
    fn drain(&mut self, device_id: &str, carried: &HashSet<i64>, now: i64) {
        let name = self.label_of(device_id);
        let entries = store::outbox_for(&self.db.lock().unwrap(), device_id);
        for e in entries {
            let Some(&sid) = self.current.get(device_id) else {
                store::bump_outbox(&self.db.lock().unwrap(), e.id, "the phone went away");
                return;
            };
            let summary = e.clip_id.and_then(|id| self.db.lock().unwrap().summary_of(id).ok().flatten());
            let Some(summary) = summary else {
                store::remove_outbox(&self.db.lock().unwrap(), e.id);
                continue;
            };
            // Queued before it read as a secret: never.
            if self.masked_or_secret(&summary) {
                store::remove_outbox(&self.db.lock().unwrap(), e.id);
                continue;
            }
            if !store::text_shaped(summary.content_type) {
                let db = self.db.clone();
                self.transfers.send(&db.lock().unwrap(), summary.id, device_id, &name, now);
                store::remove_outbox(&self.db.lock().unwrap(), e.id);
                continue;
            }
            self.send_live(sid, device_id, summary.id, e.created_at, now, &name, carried.contains(&summary.id));
            store::remove_outbox(&self.db.lock().unwrap(), e.id);
        }
    }

    /// A session ended: a send still in its window either counts as sent (the phone closed it, as
    /// it does going to the background) or goes back to the outbox, and the phone isn't
    /// responding.
    fn session_closed(&mut self, sid: SessionId, peer_closed: bool, now: i64) {
        let Some(s) = self.sessions.remove(&sid) else { return };
        // No longer current before its transfers settle, so what waits goes to the outbox rather
        // than out on this socket.
        let was_current = s.device_id.as_ref().is_some_and(|id| self.current.get(id) == Some(&sid));
        if was_current {
            self.current.remove(s.device_id.as_ref().unwrap());
        }
        self.transfers.session_closed(sid);
        let mut n = Vec::new();
        self.apply_transfers(now, &mut n);
        let pending = self.in_flight.remove(&sid).unwrap_or_default();
        let Some(id) = s.device_id else { return };
        if !was_current {
            return;
        }
        if !self.devices().iter().any(|d| d.device_id == id) {
            return; // unpaired meanwhile
        }
        store::mark_seen(&self.db.lock().unwrap(), &id, now, None, None);
        let live: Vec<InFlight> = pending.into_iter().filter(|p| now - p.sent_at < IN_FLIGHT_MS).collect();
        if live.is_empty() || peer_closed {
            for p in live {
                self.delivery.insert(p.clip_id, Delivery::SentTo(p.phone, now));
            }
            return;
        }
        self.not_responding.insert(id.clone());
        let db = self.db.clone();
        let db = db.lock().unwrap();
        for p in live {
            store::enqueue_resend(&db, &id, p.clip_id, now, Some(p.created_at));
            let reason = format!("{} isn't responding · will retry", p.phone);
            self.delivery.insert(p.clip_id, Delivery::NotDelivered(p.phone, reason));
        }
    }

    /// The caption's Retry: drains now what's connected; for a phone that's away, says what's
    /// true (the desktop can't call a phone).
    pub fn retry(&mut self, now: i64) -> Option<String> {
        if self.port_in_use && !self.devices().is_empty() {
            if self.bring_up(now).is_err() {
                return Some(format!("Port {} is still in use by another program", self.port));
            }
            self.port_in_use = false;
        }
        let mut message = None;
        for d in self.devices() {
            if self.current.contains_key(&d.device_id) {
                self.not_responding.remove(&d.device_id);
                self.drain(&d.device_id, &HashSet::new(), now);
            } else if (self.waiting_for(&d) > 0 || self.not_responding.contains(&d.device_id)) && message.is_none() {
                message = Some(format!("Clips go when {} reconnects. Open Clippy on the phone.", d.label()));
            }
        }
        self.changed = true;
        message
    }

    pub fn rename(&mut self, device_id: &str, label: &str) {
        store::rename_device(&self.db.lock().unwrap(), device_id, label);
        self.changed = true;
    }

    fn drop_device(&self, device_id: &str) {
        for s in self.sessions.values() {
            if s.device_id.as_deref() == Some(device_id) || s.key_device_id.as_deref() == Some(device_id) {
                s.close(1008);
            }
        }
    }

    /// Forget a phone: tell it, close its sessions, drop its row.
    pub fn unpair(&mut self, device_id: &str, now: i64) {
        for s in self.sessions.values() {
            if s.device_id.as_deref() == Some(device_id) {
                s.send(Envelope::new("core", "UNPAIR", json!({})));
            }
        }
        self.drop_device(device_id);
        self.forget(device_id, now);
    }

    fn forget(&mut self, device_id: &str, now: i64) {
        if let Some(sid) = self.current.remove(device_id) {
            self.in_flight.remove(&sid);
        }
        store::delete_pairing(&self.db.lock().unwrap(), device_id);
        self.problems.remove(device_id);
        self.activity.remove(device_id);
        self.refresh_candidates(now);
        if self.devices().is_empty() && self.pending.is_none() {
            self.stop_server();
        }
        self.changed = true;
    }
}
