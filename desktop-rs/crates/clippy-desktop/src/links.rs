//! A link's page title and icon, fetched once with v0.4.2's safety rules. Port of 0.5's
//! `links/link_preview.dart`: http(s) only; localhost, `.local` and any host resolving to a
//! private, loopback, link-local, CGNAT, multicast or unspecified address refused, checked again
//! at every redirect; the connection goes to the address that was checked (no DNS rebinding); at
//! most 3 redirects, 512 KB of HTML, a 100 KB icon, 3 s in all; no proxy.

use std::io::Read;
use std::net::{IpAddr, SocketAddr, ToSocketAddrs};
use std::time::{Duration, Instant};

const MAX_HTML: u64 = 512 * 1024;
const MAX_ICON: u64 = 100 * 1024;
const MAX_REDIRECTS: usize = 3;

#[derive(Debug, PartialEq)]
pub struct Preview {
    /// ok, timeout, error or blocked.
    pub status: &'static str,
    pub title: Option<String>,
    pub description: Option<String>,
    /// The icon as PNG (the column is favicon_png).
    pub icon_png: Option<Vec<u8>>,
}

impl Preview {
    fn bare(status: &'static str) -> Preview {
        Preview { status, title: None, description: None, icon_png: None }
    }
}

fn private_v4(a: u8, b: u8) -> bool {
    a == 0 || a == 10 || a == 127 || a >= 224 || (a == 100 && (64..=127).contains(&b)) || (a == 169 && b == 254) || (a == 172 && (16..=31).contains(&b)) || (a == 192 && b == 168)
}

/// Loopback, private, link-local, CGNAT, multicast and unspecified addresses, IPv4 inside IPv6
/// included.
pub fn is_private(ip: IpAddr) -> bool {
    match ip {
        IpAddr::V4(v) => {
            let o = v.octets();
            private_v4(o[0], o[1])
        }
        IpAddr::V6(v) => {
            let b = v.octets();
            if b[..15].iter().all(|x| *x == 0) && (b[15] == 0 || b[15] == 1) {
                return true; // :: and ::1
            }
            let zeros = |from: usize, to: usize| b[from..to].iter().all(|x| *x == 0);
            let mapped = zeros(0, 10) && b[10] == 0xff && b[11] == 0xff;
            let compatible = zeros(0, 12);
            let siit = zeros(0, 8) && b[8] == 0xff && b[9] == 0xff && b[10] == 0 && b[11] == 0;
            let nat64 = b[0] == 0 && b[1] == 0x64 && b[2] == 0xff && b[3] == 0x9b && zeros(4, 12);
            if mapped || compatible || siit || nat64 {
                return private_v4(b[12], b[13]);
            }
            b[0] == 0xfc || b[0] == 0xfd || (b[0] == 0xfe && (b[1] & 0xc0) == 0x80) || (b[0] == 0xfe && (b[1] & 0xc0) == 0xc0) || b[0] == 0xff
        }
    }
}

/// Resolves `host:port` and refuses it unless every address is public; the addresses returned
/// are the ones checked, so the connection can't be swapped to a private one.
fn public_addrs(host_port: &str) -> std::io::Result<Vec<SocketAddr>> {
    let blocked = || std::io::Error::new(std::io::ErrorKind::PermissionDenied, "blocked");
    let host = host_port.rsplit_once(':').map_or(host_port, |(h, _)| h).trim_matches(['[', ']']).to_lowercase();
    if host.is_empty() || host == "localhost" || host.ends_with(".localhost") || host.ends_with(".local") {
        return Err(blocked());
    }
    let addrs: Vec<SocketAddr> = host_port.to_socket_addrs()?.collect();
    if addrs.is_empty() || addrs.iter().any(|a| is_private(a.ip())) {
        return Err(blocked());
    }
    Ok(addrs)
}

fn decode_entities(s: &str) -> String {
    let re = regex::Regex::new(r"(?i)&(#x?[0-9a-f]+|amp|lt|gt|quot|apos|#39);").unwrap();
    re.replace_all(s, |c: &regex::Captures| {
        let k = c[1].to_lowercase();
        match k.as_str() {
            "amp" => "&".into(),
            "lt" => "<".into(),
            "gt" => ">".into(),
            "quot" => "\"".into(),
            "apos" | "#39" => "'".into(),
            _ => {
                let n = if let Some(h) = k.strip_prefix("#x") { u32::from_str_radix(h, 16).ok() } else { k[1..].parse().ok() };
                n.and_then(char::from_u32).map_or(c[0].to_string(), |ch| ch.to_string())
            }
        }
    })
    .into_owned()
}

fn clean(s: Option<String>, max: usize) -> Option<String> {
    let v = decode_entities(&s?).split_whitespace().collect::<Vec<_>>().join(" ");
    (!v.is_empty()).then(|| v.chars().take(max).collect())
}

/// Each `<name …>` tag in `head`, found with plain searches: linear whatever the page holds.
fn tags<'a>(head: &'a str, lower: &str, name: &str) -> Vec<&'a str> {
    let open = format!("<{name}");
    let mut out = Vec::new();
    let mut at = 0;
    while let Some(i) = lower[at..].find(&open).map(|i| i + at) {
        let after = i + open.len();
        if after < lower.len() && !matches!(lower.as_bytes()[after], b' ' | b'\t' | b'\n' | b'\r' | b'/' | b'>') {
            at = after;
            continue;
        }
        let Some(close) = lower[after..].find('>').map(|c| c + after) else { break };
        out.push(&head[i..=close]);
        at = close + 1;
    }
    out
}

fn attr(tag: &str, name: &str) -> Option<String> {
    let re = regex::Regex::new(&format!(r#"(?i){name}\s*=\s*["']([^"']*)["']"#)).ok()?;
    re.captures(tag).map(|c| c[1].to_string())
}

/// og:title, else `<title>`; og:description, else description; and the best icon href
/// (apple-touch or PNG preferred). Only the head is read: up to `</head>`, at most 64 KB.
pub fn parse_html_meta(html: &str) -> (Option<String>, Option<String>, Option<String>) {
    let mut cut = html.len().min(64 * 1024);
    while !html.is_char_boundary(cut) {
        cut -= 1;
    }
    let mut head = &html[..cut];
    // Lower-cased in ASCII only, so byte offsets stay the same as `head`'s.
    let mut lower = head.to_ascii_lowercase();
    if let Some(end) = lower.find("</head>") {
        head = &head[..end];
        lower.truncate(end);
    }
    let meta = |prop: &str| {
        tags(head, &lower, "meta")
            .into_iter()
            .find(|t| attr(t, "property").or_else(|| attr(t, "name")).is_some_and(|p| p.to_lowercase() == prop))
            .and_then(|t| attr(t, "content"))
    };
    let mut title = meta("og:title");
    if title.is_none()
        && let Some(t) = lower.find("<title")
        && let Some(open) = lower[t..].find('>').map(|o| o + t)
        && let Some(close) = lower[open..].find("</title>").map(|c| c + open)
    {
        title = Some(head[open + 1..close].to_string());
    }
    let description = meta("og:description").or_else(|| meta("description"));
    let mut icon: Option<String> = None;
    for tag in tags(head, &lower, "link") {
        let rel = attr(tag, "rel").unwrap_or_default().to_lowercase();
        let Some(href) = attr(tag, "href") else { continue };
        if !rel.split_whitespace().any(|r| r == "icon" || r == "apple-touch-icon") {
            continue;
        }
        let png = href.to_lowercase().split('?').next().unwrap_or("").ends_with(".png");
        if icon.is_none() || rel.contains("apple-touch-icon") || png {
            icon = Some(href);
        }
    }
    (clean(title, 300), clean(description, 500), icon)
}

/// A GET with per-hop checks and at most 3 redirects. (final url, body, content type)
fn fetch_capped(agent: &ureq::Agent, start: &str, cap: u64, deadline: Instant) -> Result<(String, Vec<u8>, String), &'static str> {
    let mut url = start.to_string();
    for _ in 0..=MAX_REDIRECTS {
        let lower = url.to_lowercase();
        if !(lower.starts_with("http://") || lower.starts_with("https://")) {
            return Err("blocked");
        }
        let left = deadline.saturating_duration_since(Instant::now());
        if left.is_zero() {
            return Err("timeout");
        }
        let res = agent
            .get(&url)
            .timeout(left)
            .set("User-Agent", "Clippy link preview")
            .set("Accept", "text/html,image/*;q=0.9,*/*;q=0.5")
            .call();
        let res = match res {
            Ok(r) => r,
            Err(ureq::Error::Status(code, r)) if (300..400).contains(&code) => r,
            Err(ureq::Error::Status(..)) => return Err("error"),
            Err(ureq::Error::Transport(t)) => {
                let msg = t.to_string();
                return Err(if msg.contains("blocked") {
                    "blocked"
                } else if msg.to_lowercase().contains("timed out") || msg.contains("timeout") {
                    "timeout"
                } else {
                    "error"
                });
            }
        };
        if (300..400).contains(&res.status()) {
            let Some(location) = res.header("location") else { return Err("error") };
            url = res.get_url().parse::<url::Url>().ok().and_then(|base| base.join(location).ok()).map(|u| u.to_string()).ok_or("error")?;
            continue;
        }
        let kind = res.content_type().to_string();
        let final_url = res.get_url().to_string();
        let mut body = Vec::new();
        res.into_reader().take(cap + 1).read_to_end(&mut body).map_err(|_| "error")?;
        return Ok((final_url, body, kind));
    }
    Err("error")
}

/// The icon as PNG, whatever format it came in.
fn icon_png(bytes: &[u8]) -> Option<Vec<u8>> {
    let img = image::load_from_memory(bytes).ok()?;
    let mut out = Vec::new();
    img.write_to(&mut std::io::Cursor::new(&mut out), image::ImageFormat::Png).ok()?;
    Some(out)
}

/// Fetches `url`'s title and icon within 3 s in all. A page that was read is `ok` even if its
/// icon is slow or missing.
pub fn fetch_preview(url: &str) -> Preview {
    let deadline = Instant::now() + Duration::from_secs(3);
    let agent = ureq::AgentBuilder::new().redirects(0).resolver(|hp: &str| public_addrs(hp)).timeout(Duration::from_secs(3)).build();
    let (page_url, body, kind) = match fetch_capped(&agent, url.trim(), MAX_HTML, deadline) {
        Ok(p) => p,
        Err(status) => return Preview::bare(status),
    };
    if !kind.to_lowercase().contains("html") {
        return Preview::bare("ok");
    }
    let body = &body[..body.len().min(MAX_HTML as usize)];
    let (title, description, icon_href) = parse_html_meta(&String::from_utf8_lossy(body));
    let icon_url = page_url.parse::<url::Url>().ok().and_then(|base| base.join(icon_href.as_deref().unwrap_or("/favicon.ico")).ok());
    let icon = icon_url.and_then(|u| fetch_capped(&agent, u.as_str(), MAX_ICON, deadline).ok()).and_then(|(_, bytes, kind)| {
        (kind.to_lowercase().starts_with("image/") && !bytes.is_empty() && bytes.len() as u64 <= MAX_ICON).then(|| icon_png(&bytes)).flatten()
    });
    Preview { status: "ok", title, description, icon_png: icon }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn private_addresses() {
        for a in ["10.1.2.3", "127.0.0.1", "192.168.1.1", "172.20.0.1", "169.254.1.1", "100.64.0.1", "0.0.0.0", "224.0.0.1", "::1", "::", "fe80::1", "fd00::1", "::ffff:192.168.1.1", "64:ff9b::a00:1"] {
            assert!(is_private(a.parse().unwrap()), "{a}");
        }
        for a in ["8.8.8.8", "1.1.1.1", "2606:4700::1111", "::ffff:8.8.8.8"] {
            assert!(!is_private(a.parse().unwrap()), "{a}");
        }
    }

    #[test]
    fn local_hosts_are_blocked_before_any_lookup() {
        for h in ["localhost:80", "printer.local:80", "x.localhost:443", "127.0.0.1:80", "[::1]:443", "192.168.0.1:80"] {
            assert!(public_addrs(h).is_err(), "{h}");
        }
    }

    #[test]
    fn heads_are_read() {
        let html = r#"<html><HEAD><title>Plain &amp; simple</title>
            <meta property="og:title" content="The   OG &quot;title&quot;">
            <meta name="description" content="About it">
            <link rel="icon" href="/favicon.ico"><link rel="shortcut icon" href="/i.png?v=2">
            </head><body><meta property="og:title" content="not this"></body></html>"#;
        let (t, d, i) = parse_html_meta(html);
        assert_eq!(t.as_deref(), Some("The OG \"title\""));
        assert_eq!(d.as_deref(), Some("About it"));
        assert_eq!(i.as_deref(), Some("/i.png?v=2"));
        let (t, ..) = parse_html_meta("<head><title>\n  Only  title </title></head>");
        assert_eq!(t.as_deref(), Some("Only title"));
        // A huge crafted page stays fast: the head is cut at 64 KB and searched linearly.
        let evil = format!("<head>{}", "<meta a='".repeat(200_000));
        let start = Instant::now();
        let _ = parse_html_meta(&evil);
        assert!(start.elapsed() < Duration::from_secs(2));
    }

    #[test]
    fn a_local_link_is_blocked() {
        assert_eq!(fetch_preview("http://127.0.0.1:9/").status, "blocked");
        assert_eq!(fetch_preview("http://router.local/").status, "blocked");
        assert_eq!(fetch_preview("ftp://example.com/").status, "blocked");
    }

    /// Over the network: `cargo test -- --ignored live_page`.
    #[test]
    #[ignore]
    fn live_page() {
        let p = fetch_preview("https://example.com/");
        assert_eq!(p.status, "ok");
        assert_eq!(p.title.as_deref(), Some("Example Domain"));
    }
}
