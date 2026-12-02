//! Two-factor secrets in Electron's safeStorage format on Windows, so v0.4.2 and this app read
//! each other's codes: Chromium os_crypt `v10` blobs, AES-256-GCM (12-byte nonce, then the
//! ciphertext and its 16-byte tag), with a key that `Local State` keeps under
//! `os_crypt.encrypted_key` as "DPAPI" + a DPAPI blob for this Windows user. Blobs without the
//! prefix are Chromium's older plain DPAPI ones, read but never written.

use std::path::{Path, PathBuf};

use aes_gcm::aead::{Aead, KeyInit};
use aes_gcm::{Aes256Gcm, Nonce};
use anyhow::{Context, Result, anyhow, bail};
use base64::Engine;
use base64::engine::general_purpose::STANDARD as B64;
use clippy_core::codes::Cipher;
use windows::Win32::Foundation::{HLOCAL, LocalFree};
use windows::Win32::Security::Cryptography::{CRYPT_INTEGER_BLOB, CryptProtectData, CryptUnprotectData};

pub struct SafeStorage {
    key: Option<[u8; 32]>,
    problem: String,
}

fn dpapi(data: &[u8], protect: bool) -> Result<Vec<u8>> {
    let input = CRYPT_INTEGER_BLOB { cbData: data.len() as u32, pbData: data.as_ptr() as *mut u8 };
    let mut out = CRYPT_INTEGER_BLOB::default();
    unsafe {
        if protect {
            CryptProtectData(&input, None, None, None, None, 0, &mut out)?;
        } else {
            CryptUnprotectData(&input, None, None, None, None, 0, &mut out)?;
        }
        let bytes = std::slice::from_raw_parts(out.pbData, out.cbData as usize).to_vec();
        let _ = LocalFree(Some(HLOCAL(out.pbData as *mut _)));
        Ok(bytes)
    }
}

fn read_key(local_state: &Path) -> Result<Option<[u8; 32]>> {
    let text = match std::fs::read_to_string(local_state) {
        Ok(t) => t,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(None),
        Err(e) => return Err(e.into()),
    };
    let json: serde_json::Value = serde_json::from_str(&text).context("Local State isn't JSON")?;
    let Some(enc) = json.pointer("/os_crypt/encrypted_key").and_then(|v| v.as_str()) else { return Ok(None) };
    let blob = B64.decode(enc).context("the key isn't base64")?;
    let Some(blob) = blob.strip_prefix(b"DPAPI") else { bail!("the key isn't a DPAPI one") };
    let key = dpapi(blob, false).context("Windows wouldn't unlock the key (another Windows user's?)")?;
    Ok(Some(key.try_into().map_err(|_| anyhow!("the key isn't 32 bytes"))?))
}

/// None yet: make one as Chromium would, and keep everything else `Local State` holds.
fn create_key(local_state: &Path) -> Result<[u8; 32]> {
    let mut json: serde_json::Value = match std::fs::read_to_string(local_state) {
        Ok(t) => serde_json::from_str(&t).unwrap_or_else(|_| serde_json::json!({})),
        Err(_) => serde_json::json!({}),
    };
    let mut key = [0u8; 32];
    getrandom::fill(&mut key).map_err(|e| anyhow!("no randomness: {e}"))?;
    let blob = [b"DPAPI".as_slice(), &dpapi(&key, true)?].concat();
    let obj = json.as_object_mut().ok_or_else(|| anyhow!("Local State isn't an object"))?;
    let os_crypt = obj.entry("os_crypt").or_insert_with(|| serde_json::json!({}));
    os_crypt["encrypted_key"] = serde_json::Value::String(B64.encode(blob));
    if let Some(dir) = local_state.parent() {
        std::fs::create_dir_all(dir)?;
    }
    let tmp = local_state.with_extension("clippy-tmp");
    std::fs::write(&tmp, serde_json::to_vec(&json)?)?;
    std::fs::rename(&tmp, local_state)?;
    // Only a key that's really stored is used: one that isn't would lose every code added with it.
    match read_key(local_state)? {
        Some(k) if k == key => Ok(key),
        _ => bail!("Local State didn't keep the key"),
    }
}

impl SafeStorage {
    /// The key of the Electron profile at `user_data` (where `Local State` is), made if there's
    /// none yet.
    pub fn open(user_data: &Path) -> SafeStorage {
        let local_state: PathBuf = user_data.join("Local State");
        let key = match read_key(&local_state) {
            Ok(Some(k)) => Ok(k),
            Ok(None) => create_key(&local_state),
            Err(e) => Err(e),
        };
        match key {
            Ok(k) => SafeStorage { key: Some(k), problem: String::new() },
            Err(e) => SafeStorage { key: None, problem: format!("Codes can’t be unlocked: {e:#}.") },
        }
    }

    /// A storage with this key (tests).
    pub fn with_key(key: [u8; 32]) -> SafeStorage {
        SafeStorage { key: Some(key), problem: String::new() }
    }
}

impl Cipher for SafeStorage {
    fn available(&self) -> bool {
        self.key.is_some()
    }

    fn problem(&self) -> String {
        if self.problem.is_empty() { "No key to encrypt codes with — codes can’t be stored.".into() } else { self.problem.clone() }
    }

    fn encrypt(&self, plain: &str) -> Result<Vec<u8>> {
        let key = self.key.ok_or_else(|| anyhow!(self.problem()))?;
        let mut nonce = [0u8; 12];
        getrandom::fill(&mut nonce).map_err(|e| anyhow!("no randomness: {e}"))?;
        let sealed = Aes256Gcm::new(&key.into()).encrypt(Nonce::from_slice(&nonce), plain.as_bytes()).map_err(|_| anyhow!("encryption failed"))?;
        Ok([b"v10".as_slice(), &nonce, &sealed].concat())
    }

    fn decrypt(&self, blob: &[u8]) -> Result<String> {
        let plain = if let Some(rest) = blob.strip_prefix(b"v10") {
            let key = self.key.ok_or_else(|| anyhow!(self.problem()))?;
            if rest.len() < 12 + 16 {
                bail!("not a safeStorage blob");
            }
            let (nonce, sealed) = rest.split_at(12);
            Aes256Gcm::new(&key.into()).decrypt(Nonce::from_slice(nonce), sealed).map_err(|_| anyhow!("encrypted with another key"))?
        } else if blob.starts_with(b"v11") {
            // Linux's keyring blobs: made on another computer.
            bail!("encrypted on Linux");
        } else {
            dpapi(blob, false)?
        };
        Ok(String::from_utf8(plain)?)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn round_trips_and_refuses_other_keys() {
        let s = SafeStorage::with_key([7; 32]);
        let blob = s.encrypt("JBSWY3DPEHPK3PXP").unwrap();
        assert!(blob.starts_with(b"v10"));
        assert_eq!(s.decrypt(&blob).unwrap(), "JBSWY3DPEHPK3PXP");
        assert!(SafeStorage::with_key([8; 32]).decrypt(&blob).is_err());
        assert!(s.decrypt(b"v11whatever").is_err());
    }

    #[test]
    fn dpapi_round_trips() {
        let b = dpapi(b"hello", true).unwrap();
        assert_eq!(dpapi(&b, false).unwrap(), b"hello");
    }

    #[test]
    fn a_new_profile_gets_a_key() {
        let dir = std::env::temp_dir().join(format!("clippy-ss-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(dir.join("Local State"), r#"{"browser":{"x":1}}"#).unwrap();
        let s = SafeStorage::open(&dir);
        assert!(s.available(), "{}", s.problem());
        let blob = s.encrypt("ABC").unwrap();
        // Opened again, the same key.
        assert_eq!(SafeStorage::open(&dir).decrypt(&blob).unwrap(), "ABC");
        let kept: serde_json::Value = serde_json::from_str(&std::fs::read_to_string(dir.join("Local State")).unwrap()).unwrap();
        assert_eq!(kept["browser"]["x"], 1);
        let _ = std::fs::remove_dir_all(&dir);
    }
}
