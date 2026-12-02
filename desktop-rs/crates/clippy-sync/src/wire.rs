//! The wire, v1 (`shared-protocol/README.md`): frames, envelopes, the pairing QR and the short
//! code. Byte for byte as v0.4.2 and 0.5 speak it.

use base64::Engine;
use base64::engine::general_purpose::STANDARD as B64;
use crypto_secretbox::aead::{Aead, KeyInit};
use crypto_secretbox::{Nonce, XSalsa20Poly1305};
use serde_json::{Map, Value, json};

pub const SYNC_PORT: u16 = 43117;
pub const INLINE_LIMIT: usize = 4096;
pub const CHUNK_SIZE: usize = 32768;
pub const MAX_FILE_SIZE: u64 = 10_485_760;
pub const HELLO_SKEW_MS: i64 = 300_000;
pub const PAIRING_TTL_MS: i64 = 60_000;
const NONCE_BYTES: usize = 24;

pub fn random_bytes<const N: usize>() -> [u8; N] {
    let mut b = [0u8; N];
    getrandom::fill(&mut b).expect("the OS gives randomness");
    b
}

/// One WebSocket text frame: standard padded base64 of
/// nonce (24 bytes) ‖ crypto_secretbox_easy(plaintext, nonce, psk).
pub fn seal_frame(psk: &[u8; 32], plaintext: &[u8]) -> String {
    seal_frame_with(psk, plaintext, random_bytes::<NONCE_BYTES>())
}

pub fn seal_frame_with(psk: &[u8; 32], plaintext: &[u8], nonce: [u8; NONCE_BYTES]) -> String {
    // RustCrypto's secretbox lays out the tag before the ciphertext, as libsodium's _easy does.
    let sealed = XSalsa20Poly1305::new(psk.into()).encrypt(Nonce::from_slice(&nonce), plaintext).expect("secretbox seals any length");
    B64.encode([nonce.as_slice(), &sealed].concat())
}

/// The plaintext, or None: bad base64, under 24 bytes, or the wrong key.
pub fn open_frame(psk: &[u8], frame: &str) -> Option<Vec<u8>> {
    let bytes = B64.decode(frame.trim()).ok()?;
    if bytes.len() < NONCE_BYTES || psk.len() != 32 {
        return None;
    }
    let (nonce, sealed) = bytes.split_at(NONCE_BYTES);
    XSalsa20Poly1305::new(psk.into()).decrypt(Nonce::from_slice(nonce), sealed).ok()
}

/// `{type, id, ts, plugin, payload, from?}`, in v0.4.2's key order. The desktop never sends
/// `from`; phones stamp it on everything.
#[derive(Clone, Debug, PartialEq)]
pub struct Envelope {
    pub kind: String,
    pub id: String,
    pub ts: i64,
    pub plugin: String,
    pub payload: Map<String, Value>,
    pub from: Option<(String, String)>,
}

impl Envelope {
    pub fn new(plugin: &str, kind: &str, payload: Value) -> Envelope {
        Envelope {
            kind: kind.into(),
            id: uuid4(),
            ts: clippy_core::model::now_ms(),
            plugin: plugin.into(),
            payload: payload.as_object().cloned().unwrap_or_default(),
            from: None,
        }
    }

    pub fn encode(&self) -> String {
        // serde_json keeps insertion order only with preserve_order; written by hand instead.
        let mut s = String::from("{");
        s.push_str(&format!("\"type\":{},", json!(self.kind)));
        s.push_str(&format!("\"id\":{},", json!(self.id)));
        s.push_str(&format!("\"ts\":{},", self.ts));
        s.push_str(&format!("\"plugin\":{},", json!(self.plugin)));
        s.push_str(&format!("\"payload\":{}", Value::Object(self.payload.clone())));
        if let Some((device_id, name)) = &self.from {
            s.push_str(&format!(",\"from\":{{\"device_id\":{},\"name\":{}}}", json!(device_id), json!(name)));
        }
        s.push('}');
        s
    }

    /// None when it isn't an envelope. `ts` may be any JSON number.
    pub fn decode(text: &str) -> Option<Envelope> {
        let v: Value = serde_json::from_str(text).ok()?;
        let o = v.as_object()?;
        let ts = o.get("ts")?.as_f64().filter(|t| t.is_finite())? as i64;
        let from = o.get("from").and_then(|f| {
            let id = f.get("device_id")?.as_str()?.to_string();
            Some((id, f.get("name").and_then(|n| n.as_str()).unwrap_or("").to_string()))
        });
        Some(Envelope {
            kind: o.get("type")?.as_str()?.into(),
            id: o.get("id")?.as_str()?.into(),
            ts,
            plugin: o.get("plugin")?.as_str()?.into(),
            payload: o.get("payload")?.as_object()?.clone(),
            from,
        })
    }

    pub fn str(&self, key: &str) -> Option<&str> {
        self.payload.get(key).and_then(|v| v.as_str())
    }
}

/// A version 4 UUID.
pub fn uuid4() -> String {
    let mut b: [u8; 16] = random_bytes();
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    let h = hex::encode(b);
    format!("{}-{}-{}-{}-{}", &h[..8], &h[8..12], &h[12..16], &h[16..20], &h[20..])
}

/// The QR's JSON, in v0.4.2's key order.
pub struct PairingPayload<'a> {
    pub device_id: &'a str,
    pub name: &'a str,
    pub host: &'a str,
    pub port: u16,
    pub psk: &'a [u8],
    pub pubkey: &'a [u8],
    pub ts: i64,
    pub qr_id: &'a str,
}

impl PairingPayload<'_> {
    pub fn encode(&self) -> String {
        format!(
            "{{\"v\":1,\"device_id\":{},\"name\":{},\"host\":{},\"port\":{},\"psk\":{},\"pubkey\":{},\"ts\":{},\"qr_id\":{}}}",
            json!(self.device_id),
            json!(self.name),
            json!(self.host),
            self.port,
            json!(B64.encode(self.psk)),
            json!(B64.encode(self.pubkey)),
            self.ts,
            json!(self.qr_id)
        )
    }
}

/// The PSK in lower-case base32, no padding, in groups of 4, as v0.4.2's payloadToShortCode.
pub fn short_code(psk: &[u8]) -> String {
    const ALPHA: &[u8] = b"abcdefghijklmnopqrstuvwxyz234567";
    let mut out = String::new();
    let (mut bits, mut value) = (0u32, 0u32);
    for &b in psk {
        value = ((value << 8) | b as u32) & 0xffff;
        bits += 8;
        while bits >= 5 {
            out.push(ALPHA[((value >> (bits - 5)) & 0x1f) as usize] as char);
            bits -= 5;
        }
    }
    if bits > 0 {
        out.push(ALPHA[((value << (5 - bits)) & 0x1f) as usize] as char);
    }
    out.as_bytes().chunks(4).map(|c| std::str::from_utf8(c).unwrap()).collect::<Vec<_>>().join("-")
}

/// Interfaces that aren't the LAN a phone is on: containers, VMs, VPNs.
fn is_virtual(iface: &str) -> bool {
    let i = iface.to_lowercase();
    [
        "docker", "br-", "veth", "virbr", "vnet", "tun", "tap", "wg", "tailscale", "zt", "lxc", "lxd", "podman", "cni", "flannel",
        // Windows' names for the same.
        "vethernet", "vmware", "virtualbox", "hyper-v", "loopback", "bluetooth", "wsl",
    ]
    .iter()
    .any(|p| i.starts_with(p) || (p.len() > 3 && i.contains(p)))
}

fn private(ip: &str) -> bool {
    ip.starts_with("192.168.")
        || ip.starts_with("10.")
        || ip.strip_prefix("172.").and_then(|r| r.split('.').next()).and_then(|o| o.parse::<u8>().ok()).is_some_and(|o| (16..=31).contains(&o))
}

/// The address a phone on the same Wi-Fi reaches: the default route's interface unless it's
/// virtual (a VPN); else the first private address on a real interface; else any real one.
pub fn pick_lan_address(ipv4: &[(String, String)], default_iface: Option<&str>) -> Option<String> {
    let real: Vec<&(String, String)> = ipv4.iter().filter(|(i, a)| !a.starts_with("127.") && !a.starts_with("169.254.") && !is_virtual(i)).collect();
    if let Some(d) = default_iface.filter(|d| !is_virtual(d))
        && let Some((_, a)) = real.iter().find(|(i, _)| i == d)
    {
        return Some(a.clone());
    }
    real.iter().find(|(_, a)| private(a)).or(real.first()).map(|(_, a)| a.clone())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn frames_match_libsodium() {
        // PyNaCl: crypto_secretbox(b'{"type":"HELLO"}', nonce 100..124, key 0..32), base64(nonce ‖ box).
        let key: [u8; 32] = std::array::from_fn(|i| i as u8);
        let nonce: [u8; 24] = std::array::from_fn(|i| 100 + i as u8);
        let want = "ZGVmZ2hpamtsbW5vcHFyc3R1dnd4eXp7vyVnmzNxUEw+9WlBUh2Jv3mb7bBK0+zTkrVm2HvLgWU=";
        assert_eq!(seal_frame_with(&key, br#"{"type":"HELLO"}"#, nonce), want);
        assert_eq!(open_frame(&key, want).unwrap(), br#"{"type":"HELLO"}"#);
        assert!(open_frame(&[9; 32], want).is_none());
        assert!(open_frame(&key, "not base64!").is_none());
        let round = seal_frame(&key, b"hi");
        assert_eq!(open_frame(&key, &round).unwrap(), b"hi");
    }

    #[test]
    fn envelopes_keep_v042s_key_order() {
        let mut e = Envelope::new("core", "ACK", json!({"ref_id": "x"}));
        e.id = "id1".into();
        e.ts = 5;
        assert_eq!(e.encode(), r#"{"type":"ACK","id":"id1","ts":5,"plugin":"core","payload":{"ref_id":"x"}}"#);
        let d = Envelope::decode(r#"{"type":"HELLO","id":"a","ts":1.7e12,"plugin":"core","payload":{},"from":{"device_id":"p","name":"Pixel"}}"#).unwrap();
        assert_eq!((d.kind.as_str(), d.ts, d.from.unwrap().1.as_str()), ("HELLO", 1_700_000_000_000, "Pixel"));
        assert!(Envelope::decode(r#"{"type":"X","id":"a","ts":"1","plugin":"core","payload":{}}"#).is_none());
        assert!(Envelope::decode("[]").is_none());
    }

    #[test]
    fn short_codes_and_ids() {
        let code = short_code(&[0u8; 32]);
        assert_eq!(code.len(), 52 + 12);
        assert!(code.starts_with("aaaa-aaaa"));
        let u = uuid4();
        assert_eq!(u.len(), 36);
        assert_eq!(&u[14..15], "4");
    }

    #[test]
    fn lan_addresses() {
        let ifs = vec![
            ("vEthernet (WSL)".to_string(), "172.20.0.1".to_string()),
            ("Wi-Fi".to_string(), "192.168.1.20".to_string()),
            ("Loopback".to_string(), "127.0.0.1".to_string()),
        ];
        assert_eq!(pick_lan_address(&ifs, None).as_deref(), Some("192.168.1.20"));
        assert_eq!(pick_lan_address(&ifs, Some("Wi-Fi")).as_deref(), Some("192.168.1.20"));
        assert_eq!(pick_lan_address(&ifs[2..], None), None);
    }

    #[test]
    fn pairing_payload_order() {
        let p = PairingPayload { device_id: "d", name: "n", host: "h", port: 43117, psk: &[0; 2], pubkey: &[1; 2], ts: 9, qr_id: "q" };
        assert_eq!(p.encode(), r#"{"v":1,"device_id":"d","name":"n","host":"h","port":43117,"psk":"AAA=","pubkey":"AQE=","ts":9,"qr_id":"q"}"#);
    }
}
