//! `otpauth://` links: a port of 0.5's `codes/otpauth.dart`, with Ente's quirks. Messages never
//! include the secret.

use crate::otp::{OtpAlgorithm, OtpKind, OtpParams, is_valid_base32, norm_secret};

/// Ente Auth's per-code metadata, carried in the `codeDisplay` parameter.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct EnteDisplay {
    pub pinned: bool,
    pub trashed: bool,
    pub tags: Vec<String>,
    pub note: Option<String>,
    pub position: Option<f64>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct ParsedOtp {
    pub params: OtpParams,
    pub issuer: String,
    pub account: String,
    pub display: Option<EnteDisplay>,
}

fn hex(b: u8) -> Option<u8> {
    (b as char).to_digit(16).map(|d| d as u8)
}

/// Percent-decoding that never fails: a stray `%` (as in "100% Corp") stays, and so does a run
/// that isn't UTF-8.
fn safe_decode(s: &str) -> String {
    let bytes = s.as_bytes();
    let mut out = String::new();
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' {
            // A run of %XX escapes, decoded together (multi-byte UTF-8).
            let start = i;
            let mut run = Vec::new();
            while i + 2 < bytes.len() && bytes[i] == b'%' {
                match (hex(bytes[i + 1]), hex(bytes[i + 2])) {
                    (Some(h), Some(l)) => {
                        run.push(h * 16 + l);
                        i += 3;
                    }
                    _ => break,
                }
            }
            if run.is_empty() {
                out.push('%');
                i = start + 1;
            } else {
                match String::from_utf8(run) {
                    Ok(t) => out.push_str(&t),
                    Err(_) => out.push_str(&s[start..i]),
                }
            }
        } else {
            let ch = s[i..].chars().next().unwrap();
            out.push(ch);
            i += ch.len_utf8();
        }
    }
    out
}

/// First occurrence wins, keys are case-blind, `+` is a space.
fn query(q: &str) -> Vec<(String, String)> {
    let mut out: Vec<(String, String)> = Vec::new();
    for part in q.split('&').filter(|p| !p.is_empty()) {
        let (k, v) = part.split_once('=').unwrap_or((part, ""));
        let key = safe_decode(&k.replace('+', " ")).trim().to_lowercase();
        if !key.is_empty() && !out.iter().any(|(x, _)| *x == key) {
            out.push((key, safe_decode(&v.replace('+', " "))));
        }
    }
    out
}

fn algorithm(v: Option<&str>) -> Result<OtpAlgorithm, String> {
    // Ente's legacy exports write the Dart enum name, "Algorithm.sha256".
    let lower = v.unwrap_or("").trim().to_lowercase();
    let a: String = lower.strip_prefix("algorithm.").unwrap_or(&lower).chars().filter(|c| c.is_ascii_alphanumeric()).collect();
    match a.as_str() {
        "" | "sha1" => Ok(OtpAlgorithm::Sha1),
        "sha256" => Ok(OtpAlgorithm::Sha256),
        "sha512" => Ok(OtpAlgorithm::Sha512),
        _ => Err("Unsupported algorithm (SHA1, SHA256 or SHA512 only).".into()),
    }
}

fn uint(v: Option<&str>) -> Option<u64> {
    let s = v.unwrap_or("").trim();
    (!s.is_empty() && s.chars().all(|c| c.is_ascii_digit())).then(|| s.parse().ok()).flatten()
}

/// Old Ente builds glued the period onto the issuer ("Example&period=30").
fn clean_issuer(issuer: &str) -> String {
    let re = regex::Regex::new(r"&?period=\d+$").unwrap();
    if let Some(m) = re.find(issuer)
        && m.start() > 0
        && !issuer[..m.start()].ends_with(char::is_whitespace)
    {
        return issuer[..m.start()].to_string();
    }
    issuer.to_string()
}

/// An Ente `codeDisplay` object, or None if it isn't one.
pub fn parse_ente_display(v: &serde_json::Value) -> Option<EnteDisplay> {
    let o = v.as_object()?;
    let s = |k: &str| o.get(k).and_then(|x| x.as_str()).map(str::to_string);
    Some(EnteDisplay {
        pinned: o.get("pinned").and_then(|x| x.as_bool()) == Some(true),
        trashed: o.get("trashed").and_then(|x| x.as_bool()) == Some(true),
        tags: o.get("tags").and_then(|t| t.as_array()).map(|a| a.iter().filter_map(|t| t.as_str().map(str::to_string)).collect()).unwrap_or_default(),
        note: s("note"),
        position: o.get("position").and_then(|p| p.as_f64()).filter(|p| p.is_finite()),
    })
}

fn code_display(raw: &str) -> Option<EnteDisplay> {
    let mut attempts = vec![raw.to_string()];
    if raw.to_lowercase().starts_with("%7b") {
        attempts.push(safe_decode(raw)); // double-encoded
    }
    if let Some(m) = regex::Regex::new(r"(?s)^(\{.*\})#").unwrap().captures(raw) {
        attempts.push(m[1].to_string()); // a stray '#…' after the JSON
    }
    attempts.iter().find_map(|a| serde_json::from_str::<serde_json::Value>(a).ok().and_then(|v| parse_ente_display(&v)))
}

pub fn parse_otpauth(uri: &str) -> Result<ParsedOtp, String> {
    let s = uri.trim();
    let lower = s.to_lowercase();
    if !lower.starts_with("otpauth://") {
        return Err("Not an otpauth:// link.".into());
    }
    // Several links joined into one: the next would land in this one's fields.
    if lower.matches("otpauth://").count() > 1 {
        return Err("That’s more than one link. To bring in several, use Import (Ctrl Shift O).".into());
    }
    let rest = &s["otpauth://".len()..];
    let type_end = rest.find(['/', '?']);
    let (type_raw, after_type) = match type_end {
        Some(i) => (&rest[..i], &rest[i..]),
        None => (rest, ""),
    };
    let (label_raw, query_raw) = after_type.split_once('?').unwrap_or((after_type, ""));
    let label_raw = label_raw.trim_start_matches('/');
    let params = query(query_raw);
    let get = |k: &str| params.iter().find(|(x, _)| x == k).map(|(_, v)| v.as_str());
    let ty = safe_decode(type_raw).trim().to_lowercase();
    let kind = match ty.as_str() {
        "totp" => OtpKind::Totp,
        "hotp" => OtpKind::Hotp,
        "steam" => OtpKind::Steam,
        "" => return Err("The link is missing its code type.".into()),
        _ => return Err("Unsupported code type (totp, hotp or steam).".into()),
    };
    // Decoded first, so "Issuer%3Aaccount" splits too; '+' is literal in a path.
    let label = safe_decode(label_raw);
    let (label_issuer, account) = match label.split_once(':') {
        Some((i, a)) => (i.trim().to_string(), a.trim().to_string()),
        None => (String::new(), label.trim().to_string()),
    };
    let from_param = clean_issuer(get("issuer").unwrap_or("").trim());
    let issuer = if from_param.is_empty() { label_issuer } else { from_param };
    let secret_raw = get("secret").unwrap_or("");
    if secret_raw.trim().is_empty() {
        return Err("The link has no secret.".into());
    }
    let secret = norm_secret(secret_raw);
    if !is_valid_base32(&secret) {
        return Err("The secret isn’t valid base32.".into());
    }
    // Ente makes Steam codes for any TOTP issued by "Steam".
    let kind = if kind == OtpKind::Totp && issuer.to_lowercase() == "steam" { OtpKind::Steam } else { kind };
    let algorithm = algorithm(get("algorithm"))?;
    let mut digits = uint(get("digits")).unwrap_or(6);
    let mut period = uint(get("period")).unwrap_or(0);
    if period == 0 {
        period = 30;
    }
    if kind == OtpKind::Steam {
        digits = 5;
        period = 30;
    } else if !(1..=10).contains(&digits) {
        return Err(format!("Unsupported number of digits ({digits})."));
    }
    let display = get("codedisplay").filter(|c| !c.is_empty()).and_then(code_display);
    Ok(ParsedOtp {
        params: OtpParams { kind, secret, algorithm, digits: digits as u32, period: period as u32, counter: uint(get("counter")).unwrap_or(0) },
        issuer,
        account,
        display,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_plain_link() {
        let p = parse_otpauth("otpauth://totp/Example:alice@google.com?secret=JBSWY3DPEHPK3PXP&issuer=Example").unwrap();
        assert_eq!((p.issuer.as_str(), p.account.as_str()), ("Example", "alice@google.com"));
        assert_eq!(p.params.kind, OtpKind::Totp);
        assert_eq!((p.params.digits, p.params.period), (6, 30));
        assert_eq!(p.params.algorithm, OtpAlgorithm::Sha1);
    }

    #[test]
    fn quirks() {
        // Encoded colon in the label, an issuer with a stray period, Ente's enum name.
        let p = parse_otpauth("otpauth://totp/ACME%3Abob?secret=jbsw%20y3dp&issuer=ACME&period=60&algorithm=Algorithm.sha256").unwrap();
        assert_eq!((p.issuer.as_str(), p.account.as_str(), p.params.period), ("ACME", "bob", 60));
        assert_eq!(p.params.algorithm, OtpAlgorithm::Sha256);
        assert_eq!(p.params.secret, "JBSWY3DP");
        let p = parse_otpauth("otpauth://totp/x?secret=JBSWY3DP&issuer=Example%26period%3D30").unwrap();
        assert_eq!(p.issuer, "Example");
        // Steam by issuer.
        let p = parse_otpauth("otpauth://totp/Steam:me?secret=JBSWY3DP&issuer=Steam&digits=6").unwrap();
        assert_eq!((p.params.kind, p.params.digits), (OtpKind::Steam, 5));
        // A literal "100% Corp".
        let p = parse_otpauth("otpauth://totp/100%25%20Corp:me?secret=JBSWY3DP").unwrap();
        assert_eq!(p.issuer, "100% Corp");
        let p = parse_otpauth("otpauth://totp/100% Corp:me?secret=JBSWY3DP").unwrap();
        assert_eq!(p.issuer, "100% Corp");
    }

    #[test]
    fn ente_display() {
        let p = parse_otpauth(
            "otpauth://totp/A:b?secret=JBSWY3DP&codeDisplay=%7B%22pinned%22%3Atrue%2C%22tags%22%3A%5B%22work%22%5D%2C%22trashed%22%3Afalse%7D",
        )
        .unwrap();
        let d = p.display.unwrap();
        assert!(d.pinned && !d.trashed);
        assert_eq!(d.tags, ["work"]);
    }

    #[test]
    fn refusals() {
        assert!(parse_otpauth("https://x").is_err());
        assert!(parse_otpauth("otpauth://totp/x").unwrap_err().contains("no secret"));
        assert!(parse_otpauth("otpauth://totp/x?secret=1!!").unwrap_err().contains("base32"));
        assert!(parse_otpauth("otpauth://xyz/x?secret=JBSWY3DP").unwrap_err().contains("Unsupported code type"));
        assert!(parse_otpauth("otpauth://totp/x?secret=JBSWY3DP&digits=12").unwrap_err().contains("digits"));
        assert!(parse_otpauth("otpauth://totp/a?secret=JBSWY3DP otpauth://totp/b?secret=JBSWY3DP").unwrap_err().contains("more than one"));
    }
}
