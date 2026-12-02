//! Ente Auth's encrypted exports: Argon2id from the password, then one libsodium
//! `crypto_secretstream_xchacha20poly1305` message. A port of 0.5's `codes/ente.dart`
//! `decryptEnteExport`; the secretstream pull follows libsodium's own code, so no libsodium is
//! needed.

use argon2::{Algorithm, Argon2, Params, Version};
use base64::Engine;
use base64::engine::general_purpose::STANDARD as B64;
use chacha20::cipher::{KeyIvInit, StreamCipher, StreamCipherSeek};
use chacha20::{ChaCha20, hchacha};
use poly1305::Poly1305;
use poly1305::universal_hash::KeyInit;
use zeroize::Zeroize;

#[derive(Debug, PartialEq, Eq)]
pub enum EnteError {
    WrongPassword,
    /// What's wrong with the file, in the person's words.
    Bad(String),
}

impl std::fmt::Display for EnteError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            EnteError::WrongPassword => f.write_str("Wrong password: the export couldn’t be decrypted."),
            EnteError::Bad(m) => f.write_str(m),
        }
    }
}

fn bad(m: &str) -> EnteError {
    EnteError::Bad(m.into())
}

/// libsodium's limits: crypto_pwhash_SALTBYTES, the secretstream header and ABYTES.
const SALT_BYTES: usize = 16;
const HEADER_BYTES: usize = 24;
const A_BYTES: usize = 17;
const MEM_LIMIT_MIN: u64 = 8192;
const OPS_LIMIT_MIN: u64 = 1;
/// Ente's "sensitive" Argon2id limit: a hostile file can't ask for more. Its strongest preset is
/// 4 passes over 1 GiB; twice that is the most a file may ask.
const MAX_MEM_LIMIT: u64 = 1024 * 1024 * 1024;
const MAX_OPS_LIMIT: u64 = 16;
const MAX_KDF_WORK: u64 = 8 * MAX_MEM_LIMIT;
const TAG_MESSAGE: u8 = 0;
const TAG_FINAL: u8 = 3;

fn b64(s: &str) -> Result<Vec<u8>, EnteError> {
    let mut v = s.trim().replace('-', "+").replace('_', "/");
    while v.len() % 4 != 0 {
        v.push('=');
    }
    B64.decode(v).map_err(|_| bad("The export’s data isn’t valid base64."))
}

/// libsodium's crypto_pwhash with Argon2id 1.3: memLimit in bytes, one lane.
fn pwhash(password: &[u8], salt: &[u8], ops: u64, mem: u64) -> Result<[u8; 32], EnteError> {
    let params = Params::new((mem / 1024) as u32, ops as u32, 1, Some(32)).map_err(|_| bad("The export uses key-derivation settings Clippy doesn’t support."))?;
    let mut key = [0u8; 32];
    Argon2::new(Algorithm::Argon2id, Version::V0x13, params)
        .hash_password_into(password, salt, &mut key)
        .map_err(|_| bad("The export uses key-derivation settings Clippy doesn’t support."))?;
    Ok(key)
}

/// One `crypto_secretstream_xchacha20poly1305` pull from a fresh state: the message and its tag,
/// or None when it doesn't authenticate.
fn secretstream_pull(key: &[u8; 32], header: &[u8], c: &[u8]) -> Option<(Vec<u8>, u8)> {
    if header.len() != HEADER_BYTES || c.len() < A_BYTES {
        return None;
    }
    // init_pull: k = HChaCha20(key, header[0..16]); nonce = counter 1 (LE) ‖ header[16..24].
    let mut k = hchacha::<chacha20::cipher::consts::U10>(key.into(), header[..16].into());
    let mut nonce = [0u8; 12];
    nonce[0] = 1;
    nonce[4..].copy_from_slice(&header[16..24]);
    let stream = |counter: u32, buf: &mut [u8]| {
        let mut s = ChaCha20::new(&k, &nonce.into());
        s.seek(counter as u64 * 64);
        s.apply_keystream(buf);
    };
    let mlen = c.len() - A_BYTES;
    // The Poly1305 key is the first block of keystream.
    let mut block = [0u8; 64];
    stream(0, &mut block);
    let mac = Poly1305::new(block[..32].into());
    block.zeroize();
    // No associated data, so nothing and no padding for it.
    block[0] = c[0];
    stream(1, &mut block);
    let tag = block[0];
    block[0] = c[0];
    let mut auth = Vec::with_capacity(64 + mlen + 32);
    auth.extend_from_slice(&block);
    let body = &c[1..1 + mlen];
    auth.extend_from_slice(body);
    // libsodium pads with (0x10 - 64 + mlen) & 0xf zeros: mlen % 16, not to a block boundary.
    auth.resize(auth.len() + mlen % 16, 0);
    auth.extend_from_slice(&0u64.to_le_bytes());
    auth.extend_from_slice(&((64 + mlen) as u64).to_le_bytes());
    // One continuous Poly1305 stream, as libsodium's incremental updates are.
    let want = mac.compute_unpadded(&auth);
    let stored = &c[1 + mlen..];
    // Constant time, as sodium_memcmp.
    let diff = want.iter().zip(stored).fold(0u8, |d, (a, b)| d | (a ^ b));
    k.zeroize();
    if diff != 0 {
        return None;
    }
    let mut m = body.to_vec();
    let mut k2 = hchacha::<chacha20::cipher::consts::U10>(key.into(), header[..16].into());
    let mut s = ChaCha20::new(&k2, &nonce.into());
    s.seek(2 * 64);
    s.apply_keystream(&mut m);
    k2.zeroize();
    Some((m, tag))
}

/// Decrypts an encrypted Ente export to its plain text. Seconds and up to 1 GiB: run it off the
/// UI thread.
pub fn decrypt_ente_export(json: &str, password: &str) -> Result<String, EnteError> {
    let v: serde_json::Value = serde_json::from_str(json.trim_start_matches('\u{feff}').trim()).map_err(|_| bad("The export file isn’t valid JSON."))?;
    let s = |p: &str| v.pointer(p).and_then(|x| x.as_str());
    let n = |p: &str| v.pointer(p).and_then(|x| x.as_u64());
    let (Some(data), Some(nonce), Some(salt), Some(mem), Some(ops)) =
        (s("/encryptedData"), s("/encryptionNonce"), s("/kdfParams/salt"), n("/kdfParams/memLimit"), n("/kdfParams/opsLimit"))
    else {
        return Err(bad("This isn’t an encrypted Ente Auth export."));
    };
    let version = v.get("version").and_then(|x| x.as_i64()).unwrap_or(1);
    if version != 1 {
        return Err(EnteError::Bad(format!("Unsupported Ente Auth export version ({version}).")));
    }
    let (salt, header, cipher) = (b64(salt)?, b64(nonce)?, b64(data)?);
    if salt.len() != SALT_BYTES {
        return Err(bad("The export’s key salt is malformed."));
    }
    if header.len() != HEADER_BYTES {
        return Err(bad("The export’s encryption header is malformed."));
    }
    if cipher.len() < A_BYTES {
        return Err(bad("The export’s encrypted data is truncated."));
    }
    if !(MEM_LIMIT_MIN..=MAX_MEM_LIMIT).contains(&mem) || !(OPS_LIMIT_MIN..=MAX_OPS_LIMIT).contains(&ops) || ops * mem > MAX_KDF_WORK {
        return Err(bad("The export uses key-derivation settings Clippy doesn’t support."));
    }
    let mut key = pwhash(password.as_bytes(), &salt, ops, mem)?;
    let pulled = secretstream_pull(&key, &header, &cipher);
    key.zeroize();
    let Some((message, tag)) = pulled else { return Err(EnteError::WrongPassword) };
    if tag != TAG_FINAL && tag != TAG_MESSAGE {
        return Err(bad("The export’s encrypted data is malformed."));
    }
    Ok(String::from_utf8_lossy(&message).into_owned())
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Made with libsodium (PyNaCl): crypto_pwhash Argon2id13 (ops 2, mem 64 KiB) over
    /// "correct horse", then one secretstream push with TAG_FINAL.
    const EXPORT: &str = r#"{"version": 1, "kdfParams": {"memLimit": 65536, "opsLimit": 2, "salt": "AAECAwQFBgcICQoLDA0ODw=="}, "encryptedData": "uxsQV0Fx9C9bSRNAWAdoqwUuU5jBSjLh1zTn2QfjtHiNuD3UWMi2FM+aufR5UJf5YtMsRshWahwNTP/Z2ontzXNsT9Zqxc3As96DycCAWGVo90otrkN5u5nI3hebFfxE7qXMPoYYitiQ7gHg1uR1asOCWLChIgMAzv8cnPQTxeisAkZtBUEqwSGkPPFl0acvpActgw==", "encryptionNonce": "OUoXtyrBKwMXqE/ZuPszz4Rpf6EeljD4"}"#;

    #[test]
    fn argon2id_matches_libsodium() {
        let key = pwhash(b"correct horse", &(0u8..16).collect::<Vec<_>>(), 2, 65536).unwrap();
        assert_eq!(hex::encode(key), "9c87c06898bc18516669b54a8b95d36e622946494d7a55c26f391a0406068c19");
    }

    #[test]
    fn decrypts_libsodiums_export() {
        let text = decrypt_ente_export(EXPORT, "correct horse").unwrap();
        assert!(text.starts_with("otpauth://totp/GitHub:alice?secret=JBSWY3DPEHPK3PXP"));
        assert_eq!(crate::codes::parse_ente_plain(&text).items.len(), 2);
    }

    #[test]
    fn a_block_aligned_message() {
        // 32 bytes, TAG_MESSAGE, the smallest Argon2 settings libsodium allows.
        let export = r#"{"version": 1, "kdfParams": {"memLimit": 8192, "opsLimit": 1, "salt": "AAAAAAAAAAAAAAAAAAAAAA=="}, "encryptedData": "5keAbP5Xto61eL1ePdR3Q8jtY6KJvNRUUd6GvbdVwWST3v6cHMCdRsO5MNKaHYcQFg==", "encryptionNonce": "DLGruEJGL/9rxTTswGOPvlC0QfXNYy8o"}"#;
        assert_eq!(decrypt_ente_export(export, "pw").unwrap(), "otpauth://totp/A?secret=JBSWY3DP");
    }

    #[test]
    fn refusals() {
        assert_eq!(decrypt_ente_export(EXPORT, "wrong"), Err(EnteError::WrongPassword));
        assert!(matches!(decrypt_ente_export("{}", "x"), Err(EnteError::Bad(_))));
        let greedy = EXPORT.replace("\"opsLimit\": 2", "\"opsLimit\": 99");
        assert!(matches!(decrypt_ente_export(&greedy, "x"), Err(EnteError::Bad(m)) if m.contains("key-derivation")));
    }
}
