//! HOTP, TOTP and Steam Guard codes: a port of 0.5's `codes/otp.dart` (itself v0.4.2's
//! `electron/totp/otp.ts`).

use anyhow::{Result, bail};
use hmac::{Hmac, Mac};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum OtpKind {
    Totp,
    Hotp,
    Steam,
}

impl OtpKind {
    pub fn as_str(self) -> &'static str {
        match self {
            OtpKind::Totp => "totp",
            OtpKind::Hotp => "hotp",
            OtpKind::Steam => "steam",
        }
    }

    /// The `kind` column; anything unknown reads as TOTP.
    pub fn parse(s: &str) -> OtpKind {
        match s {
            "hotp" => OtpKind::Hotp,
            "steam" => OtpKind::Steam,
            _ => OtpKind::Totp,
        }
    }

    pub fn label(self) -> &'static str {
        match self {
            OtpKind::Totp => "TOTP",
            OtpKind::Hotp => "HOTP",
            OtpKind::Steam => "Steam",
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum OtpAlgorithm {
    Sha1,
    Sha256,
    Sha512,
}

impl OtpAlgorithm {
    pub fn as_str(self) -> &'static str {
        match self {
            OtpAlgorithm::Sha1 => "SHA1",
            OtpAlgorithm::Sha256 => "SHA256",
            OtpAlgorithm::Sha512 => "SHA512",
        }
    }

    pub fn parse(s: &str) -> Result<OtpAlgorithm> {
        Ok(match s.to_uppercase().as_str() {
            "SHA1" => OtpAlgorithm::Sha1,
            "SHA256" => OtpAlgorithm::Sha256,
            "SHA512" => OtpAlgorithm::Sha512,
            other => bail!("Unsupported algorithm: {other}"),
        })
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct OtpParams {
    pub kind: OtpKind,
    /// Base32, as people paste it.
    pub secret: String,
    pub algorithm: OtpAlgorithm,
    pub digits: u32,
    pub period: u32,
    pub counter: u64,
}

const BASE32: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";
const STEAM: &[u8] = b"23456789BCDFGHJKMNPQRTVWXY";

/// A secret as stored: no spaces, hyphens or padding, upper case.
pub fn norm_secret(s: &str) -> String {
    s.chars().filter(|c| !c.is_whitespace() && *c != '-').collect::<String>().trim_end_matches('=').to_uppercase()
}

/// RFC 4648 base32, lenient about case, spaces, hyphens and trailing padding; leftover bits that
/// don't fill a byte are dropped.
pub fn base32_decode(s: &str) -> Result<Vec<u8>> {
    let clean = norm_secret(s);
    if clean.is_empty() {
        bail!("Empty base32 string");
    }
    let mut out = Vec::new();
    let (mut bits, mut value) = (0u32, 0u32);
    for ch in clean.bytes() {
        let Some(i) = BASE32.iter().position(|&b| b == ch) else { bail!("Invalid base32 character") };
        value = ((value << 5) | i as u32) & 0xffff;
        bits += 5;
        if bits >= 8 {
            bits -= 8;
            out.push(((value >> bits) & 0xff) as u8);
        }
    }
    if out.is_empty() {
        bail!("Base32 string too short");
    }
    Ok(out)
}

pub fn is_valid_base32(s: &str) -> bool {
    base32_decode(s).is_ok()
}

fn hmac_digest(algorithm: OtpAlgorithm, key: &[u8], msg: &[u8]) -> Vec<u8> {
    macro_rules! run {
        ($h:ty) => {{
            let mut m = <Hmac<$h>>::new_from_slice(key).expect("HMAC takes any key length");
            m.update(msg);
            m.finalize().into_bytes().to_vec()
        }};
    }
    match algorithm {
        OtpAlgorithm::Sha1 => run!(sha1::Sha1),
        OtpAlgorithm::Sha256 => run!(sha2::Sha256),
        OtpAlgorithm::Sha512 => run!(sha2::Sha512),
    }
}

/// RFC 4226 §5.3 dynamic truncation to 31 bits.
fn truncated(secret: &[u8], counter: u64, algorithm: OtpAlgorithm) -> u32 {
    let d = hmac_digest(algorithm, secret, &counter.to_be_bytes());
    let o = (d[d.len() - 1] & 0x0f) as usize;
    u32::from_be_bytes([d[o], d[o + 1], d[o + 2], d[o + 3]]) & 0x7fff_ffff
}

pub fn hotp(secret: &[u8], counter: u64, digits: u32, algorithm: OtpAlgorithm) -> Result<String> {
    // A 31-bit value has at most 10 decimal digits.
    if !(1..=10).contains(&digits) {
        bail!("Invalid digits: {digits}");
    }
    let n = truncated(secret, counter, algorithm) as u64 % 10u64.pow(digits);
    Ok(format!("{n:0width$}", width = digits as usize))
}

fn time_counter(time_ms: i64, period: u32) -> Result<u64> {
    if period < 1 {
        bail!("Invalid period: {period}");
    }
    Ok((time_ms.max(0) / (period as i64 * 1000)) as u64)
}

pub fn totp(secret: &[u8], time_ms: i64, digits: u32, period: u32, algorithm: OtpAlgorithm) -> Result<String> {
    hotp(secret, time_counter(time_ms, period)?, digits, algorithm)
}

/// Steam Guard: the HOTP integer as 5 characters of Steam's alphabet.
pub fn steam_code(secret: &[u8], time_ms: i64, period: u32) -> Result<String> {
    let mut n = truncated(secret, time_counter(time_ms, period)?, OtpAlgorithm::Sha1) as usize;
    let mut out = String::new();
    for _ in 0..5 {
        out.push(STEAM[n % STEAM.len()] as char);
        n /= STEAM.len();
    }
    Ok(out)
}

pub fn generate(p: &OtpParams, time_ms: i64) -> Result<String> {
    let key = base32_decode(&p.secret)?;
    match p.kind {
        OtpKind::Hotp => hotp(&key, p.counter, p.digits, p.algorithm),
        OtpKind::Steam => steam_code(&key, time_ms, if p.period == 0 { 30 } else { p.period }),
        OtpKind::Totp => totp(&key, time_ms, p.digits, p.period, p.algorithm),
    }
}

/// Whole seconds until the current code rolls over: 1..=period, the period itself at an exact
/// boundary.
pub fn seconds_remaining(period: u32, time_ms: i64) -> u32 {
    let window = period.max(1) as i64 * 1000;
    let elapsed = time_ms.rem_euclid(window);
    ((window - elapsed) as f64 / 1000.0).ceil() as u32
}

/// "123 456", "1234 5678", "1234 567": halves, the first the longer.
pub fn group_code(code: &str) -> String {
    let chars: Vec<char> = code.chars().collect();
    if chars.len() < 6 {
        return code.to_string();
    }
    let half = chars.len().div_ceil(2);
    format!("{} {}", chars[..half].iter().collect::<String>(), chars[half..].iter().collect::<String>())
}

#[cfg(test)]
mod tests {
    use super::*;

    // RFC 6238 appendix B's seeds: "12345678901234567890" repeated to the hash's size.
    const SEED20: &[u8] = b"12345678901234567890";
    const SEED32: &[u8] = b"12345678901234567890123456789012";
    const SEED64: &[u8] = b"1234567890123456789012345678901234567890123456789012345678901234";

    #[test]
    fn rfc4226_hotp() {
        let want = ["755224", "287082", "359152", "969429", "338314", "254676", "287922", "162583", "399871", "520489"];
        for (i, w) in want.iter().enumerate() {
            assert_eq!(hotp(SEED20, i as u64, 6, OtpAlgorithm::Sha1).unwrap(), *w);
        }
    }

    #[test]
    fn rfc6238_totp() {
        let cases: [(i64, &str, &str, &str); 3] =
            [(59, "94287082", "46119246", "90693936"), (1111111109, "07081804", "68084774", "25091201"), (20000000000, "65353130", "77737706", "47863826")];
        for (t, s1, s256, s512) in cases {
            let ms = t * 1000;
            assert_eq!(totp(SEED20, ms, 8, 30, OtpAlgorithm::Sha1).unwrap(), s1);
            assert_eq!(totp(SEED32, ms, 8, 30, OtpAlgorithm::Sha256).unwrap(), s256);
            assert_eq!(totp(SEED64, ms, 8, 30, OtpAlgorithm::Sha512).unwrap(), s512);
        }
    }

    #[test]
    fn base32_is_lenient() {
        assert_eq!(base32_decode("GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ").unwrap(), SEED20);
        assert_eq!(base32_decode("gezd gnbv-gy3t qojq gezd gnbv gy3t qojq====").unwrap(), SEED20);
        assert!(base32_decode("not base32!").is_err());
        assert!(base32_decode("").is_err());
    }

    #[test]
    fn steam_and_helpers() {
        let code = steam_code(SEED20, 59_000, 30).unwrap();
        assert_eq!(code.len(), 5);
        assert!(code.bytes().all(|b| STEAM.contains(&b)));
        assert_eq!(seconds_remaining(30, 0), 30);
        assert_eq!(seconds_remaining(30, 29_001), 1);
        assert_eq!(seconds_remaining(30, 15_500), 15);
        assert_eq!(group_code("123456"), "123 456");
        assert_eq!(group_code("1234567"), "1234 567");
        assert_eq!(group_code("ABCDE"), "ABCDE");
    }
}
