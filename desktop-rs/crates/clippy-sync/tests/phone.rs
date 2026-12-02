//! A fake phone against the real server over loopback, as 0.5's tool/it/sync.sh does against
//! v0.4.2 and 0.5: pairing by the QR's key, HELLO's rules, ACK / THEME / backfill, Send, a clip
//! from the phone, and UNPAIR.

use std::net::{IpAddr, Ipv4Addr, TcpStream};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use base64::Engine;
use base64::engine::general_purpose::STANDARD as B64;
use clippy_core::db::Db;
use clippy_core::model::{ContentType, now_ms};
use clippy_sync::service::{Notice, PairingState, Policy, SendResult, SyncService};
use clippy_sync::store;
use clippy_sync::wire::{Envelope, open_frame, seal_frame};
use ed25519_dalek::{Signer, SigningKey};
use serde_json::{Value, json};
use tungstenite::{Message, WebSocket};

fn policy() -> Policy {
    Policy { auto_sync_outgoing: true, auto_sync_incoming: true, theme_mode: "oled".into(), accent: None }
}

struct Phone {
    ws: WebSocket<TcpStream>,
    psk: [u8; 32],
    key: SigningKey,
    id: String,
}

impl Phone {
    fn connect(port: u16, psk: [u8; 32], key: SigningKey, id: &str) -> Phone {
        let stream = TcpStream::connect(("127.0.0.1", port)).unwrap();
        stream.set_read_timeout(Some(Duration::from_millis(50))).unwrap();
        let (ws, _) = tungstenite::client::client(format!("ws://127.0.0.1:{port}/"), stream).unwrap();
        Phone { ws, psk, key, id: id.into() }
    }

    fn send(&mut self, plugin: &str, kind: &str, payload: Value) -> Envelope {
        let mut e = Envelope::new(plugin, kind, payload);
        e.from = Some((self.id.clone(), "Pixel".into()));
        self.ws.send(Message::text(seal_frame(&self.psk, e.encode().as_bytes()))).unwrap();
        e
    }

    fn hello(&mut self, ts: i64, good_signature: bool) -> Envelope {
        let nonce = B64.encode(clippy_sync::wire::random_bytes::<16>());
        let signed = format!("{}|{ts}|{nonce}", self.id);
        let mut sig = self.key.sign(signed.as_bytes()).to_bytes();
        if !good_signature {
            sig[0] ^= 1;
        }
        let mut e = Envelope::new(
            "core",
            "HELLO",
            json!({"device_id": self.id, "name": "Pixel", "version": "0.4.0", "pubkey": B64.encode(self.key.verifying_key().to_bytes()),
                   "nonce": nonce, "signature": B64.encode(sig), "os": "Android 15"}),
        );
        e.ts = ts;
        self.ws.send(Message::text(seal_frame(&self.psk, e.encode().as_bytes()))).unwrap();
        e
    }

    /// Envelopes until none come for a while, or the socket closes (Err with the close code).
    fn read(&mut self, svc: &mut SyncService, for_ms: u64) -> Result<Vec<Envelope>, Option<u16>> {
        let mut out = Vec::new();
        let until = Instant::now() + Duration::from_millis(for_ms);
        while Instant::now() < until {
            svc.poll(now_ms(), &policy());
            match self.ws.read() {
                Ok(Message::Text(t)) => out.push(Envelope::decode(std::str::from_utf8(&open_frame(&self.psk, &t).unwrap()).unwrap()).unwrap()),
                Ok(Message::Close(f)) => return Err(f.map(|f| u16::from(f.code))),
                Ok(_) => {}
                Err(tungstenite::Error::Io(e)) if matches!(e.kind(), std::io::ErrorKind::WouldBlock | std::io::ErrorKind::TimedOut) => {}
                Err(_) => return Err(None),
            }
        }
        Ok(out)
    }
}

fn kinds(v: &[Envelope]) -> Vec<&str> {
    v.iter().map(|e| e.kind.as_str()).collect()
}

#[test]
fn a_phone_pairs_syncs_and_unpairs() {
    let db = Arc::new(Mutex::new(Db::open_in_memory().unwrap()));
    let clip = db.lock().unwrap().insert_clip(ContentType::Text, b"from the desktop", "text/plain", "from the desktop", None, now_ms() - 1000, None, None).unwrap();
    let mut svc = SyncService::new(db.clone(), "0.5.0-test");
    svc.bind_to(IpAddr::V4(Ipv4Addr::LOCALHOST), 0);
    svc.host_override = Some("127.0.0.1".into());

    // Pairing: the QR carries the key.
    svc.begin_pairing(now_ms());
    let Some(PairingState::Waiting { qr_json, .. }) = svc.pairing().cloned() else { panic!("no code") };
    let qr: Value = serde_json::from_str(&qr_json).unwrap();
    assert_eq!(qr["v"], 1);
    let port = qr["port"].as_u64().unwrap() as u16;
    let psk: [u8; 32] = B64.decode(qr["psk"].as_str().unwrap()).unwrap().try_into().unwrap();
    let key = SigningKey::from_bytes(&[3; 32]);
    let mut phone = Phone::connect(port, psk, key.clone(), "pixel-1");
    let hello = phone.hello(now_ms(), true);
    let got = phone.read(&mut svc, 600).expect("open");
    assert_eq!(kinds(&got)[..2], ["ACK", "THEME"]);
    assert_eq!(got[0].str("ref_id"), Some(hello.id.as_str()));
    assert_eq!(got[1].str("mode"), Some("oled"));
    let backfill: Vec<&Envelope> = got.iter().filter(|e| e.kind == "CLIP_NEW").collect();
    assert_eq!(backfill.len(), 1, "the one clip, as backfill");
    assert!(matches!(svc.pairing(), Some(PairingState::Paired(_))));
    let phones = svc.phones();
    assert_eq!((phones.len(), phones[0].connected, phones[0].device.os.as_deref()), (1, true, Some("Android 15")));

    // Send to phone: in full, live.
    assert_eq!(svc.send(clip.id, None, now_ms()), SendResult::Sent("Pixel".into()));
    let got = phone.read(&mut svc, 300).expect("open");
    assert_eq!(got.iter().filter(|e| e.kind == "CLIP_NEW").count(), 1);

    // A clip from the phone lands, labelled by its session.
    phone.send("clipboard", "CLIP_NEW", json!({"kind": "text", "mime": "text/plain", "preview": "hi", "hash": "x", "content_inline": B64.encode("from the phone")}));
    let mut landed = None;
    let until = Instant::now() + Duration::from_millis(600);
    while landed.is_none() && Instant::now() < until {
        for n in svc.poll(now_ms(), &policy()) {
            let Notice::RemoteClip(id) = n;
            landed = Some(id);
        }
        std::thread::sleep(Duration::from_millis(10));
    }
    let landed = db.lock().unwrap().summary_of(landed.expect("a clip from the phone")).unwrap().unwrap();
    assert_eq!(landed.source_device_name.as_deref(), Some("Pixel"));
    drop(phone);
    let _ = svc.poll(now_ms(), &policy());

    // Reconnecting: a good signature is let in, a bad one is refused with 1008.
    let mut again = Phone::connect(port, psk, key.clone(), "pixel-1");
    again.hello(now_ms(), true);
    assert_eq!(kinds(&again.read(&mut svc, 400).expect("open"))[..2], ["ACK", "THEME"]);
    drop(again);
    let mut forged = Phone::connect(port, psk, key.clone(), "pixel-1");
    forged.hello(now_ms(), false);
    assert_eq!(forged.read(&mut svc, 800), Err(Some(1008)));
    assert!(svc.phones()[0].problem.as_deref().is_some_and(|p| p.contains("key doesn't match")));
    // A clock 10 minutes off is said so.
    let mut late = Phone::connect(port, psk, key.clone(), "pixel-1");
    late.hello(now_ms() - 600_000, true);
    assert_eq!(late.read(&mut svc, 800), Err(Some(1008)));
    assert!(svc.phones()[0].problem.as_deref().is_some_and(|p| p.contains("clock is 10 min off")));

    // A stranger's key is closed at once.
    let mut stranger = Phone::connect(port, [9; 32], key.clone(), "pixel-1");
    stranger.hello(now_ms(), true);
    assert!(stranger.read(&mut svc, 800).is_err());

    // UNPAIR from the phone forgets it.
    let mut last = Phone::connect(port, psk, key, "pixel-1");
    last.hello(now_ms(), true);
    let _ = last.read(&mut svc, 300);
    last.send("core", "UNPAIR", json!({}));
    let _ = last.read(&mut svc, 400);
    assert!(store::paired_devices(&db.lock().unwrap()).is_empty());
    assert!(!svc.listening(), "no phone and no code: nothing listens");
}
