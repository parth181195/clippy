//! Secret-looking clips are masked behind Ctrl U in the panel and never sync. Port of 0.5's
//! `desktop_flutter/lib/capture/secret.dart`.

use std::collections::HashMap;
use std::net::IpAddr;
use std::sync::LazyLock;

use regex::Regex;

use crate::model::{ClipDto, ContentType};

static KNOWN_PREFIXES: LazyLock<Vec<Regex>> = LazyLock::new(|| {
    [
        r"^gh[pousr]_[A-Za-z0-9]{20,}$",
        r"^github_pat_[A-Za-z0-9_]{20,}$",
        r"^glpat-[A-Za-z0-9_-]{20,}$",
        r"^sk-[A-Za-z0-9_-]{20,}$",
        r"^[sr]k_(live|test)_[A-Za-z0-9]{10,}$",
        r"^xox[abposr]-[A-Za-z0-9-]{10,}$",
        r"^AKIA[0-9A-Z]{16}$",
        r"^AIza[0-9A-Za-z_-]{35}$",
        r"^eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$", // a JWT
        r"^ya29\.[A-Za-z0-9_-]{20,}$",                          // a Google OAuth token
        r"^pypi-[A-Za-z0-9_-]{50,}$",
    ]
    .iter()
    .map(|r| Regex::new(r).unwrap())
    .collect()
});

static UUID: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"(?i)^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$").unwrap());
static HEX: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"^[0-9a-fA-F]+$").unwrap());
static EMAIL: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"^[^@\s]+@[^@\s]+\.[^@\s]+$").unwrap());
static VERSION: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"^v?\d+(\.\d+)+([-+][0-9A-Za-z.+-]*)?$").unwrap());
static EXTENSION: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"\.[A-Za-z][A-Za-z0-9]{0,4}$").unwrap());
static HOSTNAME: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$").unwrap());

/// Whether `text` looks like a password, token or key: a known token shape, a PEM or PGP private
/// key, or one random-looking line (16–128 characters, no spaces, at least 3 of lower / upper /
/// digit / symbol, and either 2 digits and 3.5 bits of entropy a character, or 32+ characters and
/// 4 bits). URLs, paths, file names, host names, IP and e-mail addresses, UUIDs, hex hashes and
/// version numbers never are.
pub fn looks_secret(text: &str) -> bool {
    if text.contains("-----BEGIN") && text.contains("PRIVATE KEY") {
        return true;
    }
    let t = text.trim();
    if t.is_empty() || t.chars().any(char::is_whitespace) {
        return false;
    }
    if KNOWN_PREFIXES.iter().any(|r| r.is_match(t)) {
        return true;
    }
    // Dart's `length` counts UTF-16 units.
    let len = t.encode_utf16().count();
    if !(16..=128).contains(&len) {
        return false;
    }
    if t.contains("://") || t.starts_with("www.") || t.starts_with('/') || t.starts_with("~/") || t.starts_with("./") {
        return false;
    }
    if UUID.is_match(t) || HEX.is_match(t) || EMAIL.is_match(t) || VERSION.is_match(t) {
        return false;
    }
    if t.parse::<IpAddr>().is_ok() {
        return false;
    }
    if t.contains('/') && (t.contains('.') || t.contains(':')) {
        return false;
    }
    if EXTENSION.is_match(t) {
        return false;
    }
    if HOSTNAME.is_match(t) && t.chars().last().is_some_and(|c| c.is_ascii_alphabetic()) {
        return false;
    }
    let (mut lower, mut upper, mut digit, mut symbol) = (0, 0, 0, 0);
    for c in t.chars() {
        match c {
            'a'..='z' => lower += 1,
            'A'..='Z' => upper += 1,
            '0'..='9' => digit += 1,
            _ => symbol += 1,
        }
    }
    let classes = [lower, upper, digit, symbol].iter().filter(|&&n| n > 0).count();
    if classes < 3 {
        return false;
    }
    let e = entropy(t);
    (digit >= 2 && e >= 3.5) || (len >= 32 && e >= 4.0)
}

/// Shannon entropy in bits a character.
fn entropy(s: &str) -> f64 {
    let mut counts: HashMap<char, usize> = HashMap::new();
    for c in s.chars() {
        *counts.entry(c).or_default() += 1;
    }
    let n = s.chars().count() as f64;
    -counts.values().map(|&c| c as f64 / n).map(|p| p * p.log2()).sum::<f64>()
}

/// A clip that's masked in the panel and never syncs: text or code that looks like a secret
/// (the preview holds the first 280 characters, enough for any token).
pub fn is_masked_clip(c: &ClipDto) -> bool {
    matches!(c.content_type, ContentType::Text | ContentType::Code) && looks_secret(&c.preview)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn known_tokens_and_keys() {
        assert!(looks_secret("ghp_abcdefghijklmnopqrstuvwxyz0123456789"));
        assert!(looks_secret("AKIAIOSFODNN7EXAMPLE"));
        assert!(looks_secret("eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.c2lnbmF0dXJl"));
        assert!(looks_secret("-----BEGIN OPENSSH PRIVATE KEY-----\nabc\n-----END OPENSSH PRIVATE KEY-----"));
    }

    #[test]
    fn random_looking_passwords() {
        assert!(looks_secret("Xk9#mP2$vL7qR4wZ"));
        assert!(looks_secret("wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY"));
    }

    #[test]
    fn ordinary_text_is_not_secret() {
        for s in [
            "hello world",
            "https://example.com/a/b?c=1",
            "550e8400-e29b-41d4-a716-446655440000",
            "d41d8cd98f00b204e9800998ecf8427e",
            "someone@example.com",
            "v1.2.3-beta.4",
            "192.168.165.128",
            "src/components/ClipCard.tsx",
            "report-final-2026.pdf",
            "api.github.com",
            "ShortOne1",
            "CamelCaseIdentifierName",
        ] {
            assert!(!looks_secret(s), "{s}");
        }
    }
}
