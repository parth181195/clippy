//! Display helpers for clips: friendly app names, app colours, times, code languages, hosts and
//! sizes. Port of 0.5's `panel/clip_meta.dart`.

use std::sync::LazyLock;

use chrono::{Datelike, Local, TimeZone};
use gpui_kit::{Rgba, rgb};
use regex::Regex;

use crate::oklch::{from_oklch, luminance};

static APP_NAMES: LazyLock<Vec<(Regex, &'static str)>> = LazyLock::new(|| {
    [
        ("chromium", "Chromium"),
        ("chrome", "Chrome"),
        ("firefox", "Firefox"),
        ("brave", "Brave"),
        ("ghostty", "Ghostty"),
        (r"kgx|org\.gnome\.console", "Console"),
        (r"gnome[.-]terminal|^terminal$", "Terminal"),
        ("kitty", "kitty"),
        ("alacritty", "Alacritty"),
        ("wezterm", "WezTerm"),
        ("codium", "VSCodium"),
        ("^code$|vscode|visual-studio-code", "VS Code"),
        ("webstorm", "WebStorm"),
        ("intellij|jetbrains-idea", "IntelliJ IDEA"),
        (r"^zed$|dev\.zed", "Zed"),
        ("slack", "Slack"),
        ("discord", "Discord"),
        ("telegram", "Telegram"),
        ("figma", "Figma"),
        (r"nautilus|org\.gnome\.files", "Files"),
        ("screenshot", "Screenshot"),
        ("obsidian", "Obsidian"),
        ("spotify", "Spotify"),
        ("thunderbird", "Thunderbird"),
        ("ente", "Ente Auth"),
        ("text-editor|gedit", "Text Editor"),
        // Windows program names (the Windows port records executables).
        ("^windowsterminal$", "Terminal"),
        ("^msedge$", "Edge"),
        ("^explorer$", "File Explorer"),
        ("^notepad$", "Notepad"),
    ]
    .into_iter()
    .map(|(re, name)| (Regex::new(re).unwrap(), name))
    .collect()
});

/// "com.mitchellh.ghostty" → "Ghostty"; unknown ids → their last segment, title-cased; window
/// titles as they are, cut at 28 characters.
pub fn friendly_app(app: Option<&str>) -> Option<String> {
    let app = app.filter(|a| !a.is_empty())?;
    let s = app.to_lowercase();
    if let Some((_, name)) = APP_NAMES.iter().find(|(re, _)| re.is_match(&s)) {
        return Some(name.to_string());
    }
    if app.chars().any(char::is_whitespace) {
        let chars: Vec<char> = app.chars().collect();
        return Some(if chars.len() > 28 { chars[..27].iter().collect::<String>() + "…" } else { app.to_string() });
    }
    let last = app.rsplit('.').next().unwrap_or(app);
    let spaced = Regex::new("[-_]+").unwrap().replace_all(last, " ");
    let mut out = String::new();
    let mut prev_word = false;
    for c in spaced.chars() {
        let word = c.is_alphanumeric() || c == '_';
        if word && !prev_word {
            out.extend(c.to_uppercase());
        } else {
            out.push(c);
        }
        prev_word = word;
    }
    Some(out)
}

/// A known app's icon colour (design extract §2.1 and v0.4.2's SourceIcon set).
fn app_colour(name: &str) -> Option<Rgba> {
    Some(rgb(match name {
        "Chrome" | "Chromium" => 0x3B6FD8,
        "Slack" => 0x5B2A5E,
        "Ghostty" | "Console" | "Terminal" | "kitty" | "Alacritty" | "WezTerm" => 0x3A3A55,
        "Figma" => 0x8A4FD8,
        "Files" | "File Explorer" => 0x4F6E96,
        "Screenshot" => 0x2E7D6B,
        "VS Code" | "VSCodium" => 0x2C6FAE,
        "Firefox" => 0xE25920,
        "WebStorm" | "IntelliJ IDEA" => 0x087CFA,
        "Obsidian" => 0x7C3AED,
        "Spotify" => 0x1DB954,
        "Zed" => 0x084CCF,
        "Text Editor" => 0xC9A227,
        "Ente Auth" => 0x8F33D6,
        _ => return None,
    }))
}

/// The letter tile for a source app: its name, initial and colour.
#[derive(Clone, Debug, PartialEq)]
pub struct AppMark {
    pub name: String,
    pub initial: String,
    pub color: Rgba,
}

fn fnv1a(s: &str) -> u32 {
    let mut h: u32 = 0x811c9dc5;
    for b in s.as_bytes() {
        h = (h ^ *b as u32).wrapping_mul(0x01000193);
    }
    h
}

pub fn app_mark(app_id: Option<&str>) -> Option<AppMark> {
    let name = friendly_app(app_id)?;
    if name.is_empty() {
        return None;
    }
    let color = app_colour(&name).unwrap_or_else(|| from_oklch(0.55, 0.12, Some((fnv1a(app_id.unwrap_or("")) % 360) as f64)));
    let initial = name.chars().next().map(|c| c.to_uppercase().to_string()).unwrap_or_default();
    Some(AppMark { name, initial, color })
}

const WEEKDAYS: [&str; 7] = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];
const MONTHS: [&str; 12] = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];

/// "Just now", "13 min ago", "3 h ago", "Yesterday", "Sun", "28 Oct", "28 Oct 2025".
pub fn relative_time(created_ms: i64, now_ms: i64) -> String {
    let (Some(at), Some(now)) = (Local.timestamp_millis_opt(created_ms).single(), Local.timestamp_millis_opt(now_ms).single()) else {
        return String::new();
    };
    let secs = (now_ms - created_ms) / 1000;
    if secs < 60 {
        return "Just now".into();
    }
    if secs < 3600 {
        return format!("{} min ago", secs / 60);
    }
    let days = (now.date_naive() - at.date_naive()).num_days();
    if days <= 0 {
        return format!("{} h ago", secs / 3600);
    }
    if days == 1 {
        return "Yesterday".into();
    }
    if days < 7 {
        return WEEKDAYS[at.weekday().num_days_from_monday() as usize].into();
    }
    let date = format!("{} {}", at.day(), MONTHS[at.month0() as usize]);
    if at.year() == now.year() { date } else { format!("{date} {}", at.year()) }
}

/// The language a code clip shows in its band; `None` where v0.4.2 said the generic "code".
pub fn code_language(code: &str) -> Option<&'static str> {
    static RULES: LazyLock<Vec<(Regex, &'static str)>> = LazyLock::new(|| {
        [
            (r"(?m)\A#!.*\b(ba|z)?sh\b|^\s*[$#]\s|^(sudo|cd|ls|cat|grep|curl|echo|export|apt|git|npm|npx|pnpm|yarn|cargo|docker|kubectl|journalctl|systemctl|ssh|make)\b", "bash"),
            (r"(?im)^\s*(select|insert\s+into|update\s+\w+\s+set|create\s+(table|index)|delete\s+from)\b", "sql"),
            (r"(?i)\A\s*<(!doctype|html|div|span|[a-z]+[\s>])", "html"),
            (r"\b(fn|impl|pub\s+fn|let\s+mut)\b|::\w+|->\s*Result<", "rust"),
            (r"(?m)^\s*(package\s+\w+|func\s+\w+\()|:=", "go"),
            (r"(?m)^\s*(def\s+\w+\(|from\s+\w+(\.\w+)*\s+import|import\s+\w+$|class\s+\w+(\(.*\))?:)", "py"),
            (r"\b(interface|type)\s+\w+|:\s*(string|number|boolean|\w+\[\])\b|\w+<\w+>\(", "ts"),
            (r"\b(const|let|var|function|import|export|=>|async|await)\b", "js"),
            (r"(?m)^[\w.#:-]+\s*\{[^}]*:[^}]*;", "css"),
        ]
        .into_iter()
        .map(|(re, l)| (Regex::new(re).unwrap(), l))
        .collect()
    });
    static YAML: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?m)^\s*[\w-]+:\s+\S").unwrap());
    let src = code.trim();
    for (i, (re, lang)) in RULES.iter().enumerate() {
        // JSON is checked right after bash, as in clipMeta.
        if i == 1 && (src.starts_with('[') || src.starts_with('{')) && json::valid(src) {
            return Some("json");
        }
        if re.is_match(src) {
            return Some(lang);
        }
    }
    (YAML.is_match(src) && !src.contains([';', '{', '}'])).then_some("yaml")
}

mod json {
    //! Enough of `jsonDecode` to tell JSON from code.
    pub fn valid(s: &str) -> bool {
        let b = s.as_bytes();
        let mut i = 0;
        ws(b, &mut i);
        value(b, &mut i) && {
            ws(b, &mut i);
            i == b.len()
        }
    }
    fn ws(b: &[u8], i: &mut usize) {
        while *i < b.len() && matches!(b[*i], b' ' | b'\n' | b'\r' | b'\t') {
            *i += 1;
        }
    }
    fn seq(b: &[u8], i: &mut usize, close: u8, item: fn(&[u8], &mut usize) -> bool) -> bool {
        *i += 1;
        ws(b, i);
        if b.get(*i) == Some(&close) {
            *i += 1;
            return true;
        }
        loop {
            ws(b, i);
            if !item(b, i) {
                return false;
            }
            ws(b, i);
            match b.get(*i) {
                Some(b',') => *i += 1,
                Some(c) if *c == close => {
                    *i += 1;
                    return true;
                }
                _ => return false,
            }
        }
    }
    fn member(b: &[u8], i: &mut usize) -> bool {
        string(b, i) && {
            ws(b, i);
            b.get(*i) == Some(&b':') && {
                *i += 1;
                ws(b, i);
                value(b, i)
            }
        }
    }
    fn value(b: &[u8], i: &mut usize) -> bool {
        match b.get(*i) {
            Some(b'{') => seq(b, i, b'}', member),
            Some(b'[') => seq(b, i, b']', value),
            Some(b'"') => string(b, i),
            Some(_) => {
                for lit in [&b"true"[..], b"false", b"null"] {
                    if b[*i..].starts_with(lit) {
                        *i += lit.len();
                        return true;
                    }
                }
                let start = *i;
                while *i < b.len() && (b[*i].is_ascii_digit() || matches!(b[*i], b'.' | b'e' | b'E' | b'+' | b'-')) {
                    *i += 1;
                }
                b[start..*i].iter().any(u8::is_ascii_digit)
            }
            None => false,
        }
    }
    fn string(b: &[u8], i: &mut usize) -> bool {
        if b.get(*i) != Some(&b'"') {
            return false;
        }
        *i += 1;
        while let Some(&c) = b.get(*i) {
            *i += 1;
            match c {
                b'"' => return true,
                b'\\' => *i += 1,
                b'\n' => return false,
                _ => {}
            }
        }
        false
    }
}

/// "https://www.vercel.com/blog/x?y=1" → ("vercel.com", "/blog/x?y=1").
pub fn split_url(url: &str) -> Option<(String, String)> {
    static RE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?i)^[a-z][\w+.-]*://(?:www\.)?([^/?#\s]+)(.*)$").unwrap());
    let c = RE.captures(url.trim())?;
    Some((c[1].to_string(), c[2].to_string()))
}

/// v0.4.2's size format: B, KB, MB.
pub fn bytes_text(n: i64) -> String {
    let f = n.max(0) as f64;
    if f < 1024.0 {
        format!("{} B", n.max(0))
    } else if f < 1024.0 * 1024.0 {
        if f < 10.0 * 1024.0 { format!("{:.1} KB", f / 1024.0) } else { format!("{:.0} KB", f / 1024.0) }
    } else {
        format!("{:.1} MB", f / (1024.0 * 1024.0))
    }
}

/// "3.4 MB · JPEG": the size and the file's kind.
pub fn file_label(bytes: i64, mime: &str, name: &str) -> String {
    static EXT: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?i)\.([a-z0-9]{1,6})$").unwrap());
    let kind = match mime {
        "image/jpeg" => "JPEG".to_string(),
        "image/png" => "PNG".into(),
        "image/gif" => "GIF".into(),
        "image/webp" => "WEBP".into(),
        "application/pdf" => "PDF".into(),
        "application/zip" | "application/gzip" => "ZIP".into(),
        _ => match EXT.captures(name) {
            Some(c) => c[1].to_uppercase(),
            None if mime.contains("pdf") => "PDF".into(),
            None if mime.contains("zip") || mime.contains("gzip") => "ZIP".into(),
            None => "FILE".into(),
        },
    };
    format!("{} · {kind}", bytes_text(bytes))
}

/// Black text on a light fill, white on a dark one: relative luminance above 0.18.
pub fn ink_on(fill: Rgba) -> Rgba {
    if luminance(fill) > 0.18 { rgb(0x000000) } else { rgb(0xFFFFFF) }
}

/// A colour clip's colour: `#rgb`, `#rgba`, `#rrggbb`, `#rrggbbaa`, `rgb()`/`rgba()` and
/// `hsl()`/`hsla()`. `None` otherwise.
pub fn parse_css_color(text: &str) -> Option<Rgba> {
    let s = text.trim().to_lowercase();
    if let Some(h) = s.strip_prefix('#') {
        if !(3..=8).contains(&h.len()) || !h.chars().all(|c| c.is_ascii_hexdigit()) {
            return None;
        }
        let full: String = if h.len() == 3 || h.len() == 4 { h.chars().flat_map(|c| [c, c]).collect() } else { h.to_string() };
        let v = u32::from_str_radix(&full, 16).ok()?;
        return match full.len() {
            6 => Some(rgb(v)),
            8 => Some(gpui_kit::rgba(v)),
            _ => None,
        };
    }
    let (func, rest) = s.split_once('(')?;
    let args = rest.strip_suffix(')')?;
    if !matches!(func, "rgb" | "rgba" | "hsl" | "hsla") {
        return None;
    }
    let parts: Vec<&str> = args.split([' ', ',', '/']).filter(|p| !p.is_empty()).collect();
    if parts.len() < 3 {
        return None;
    }
    let num = |p: &str, scale: f64| -> Option<f64> {
        let v = match p.strip_suffix('%') {
            Some(n) => n.parse::<f64>().ok()? / 100.0 * scale,
            None => p.parse::<f64>().ok()?,
        };
        v.is_finite().then_some(v)
    };
    let alpha = match parts.get(3) {
        Some(p) => num(p, 1.0)?.clamp(0.0, 1.0),
        None => 1.0,
    } as f32;
    if func.starts_with("rgb") {
        let ch = |p: &str| num(p, 255.0).map(|v| (v.round().clamp(0.0, 255.0) / 255.0) as f32);
        return Some(Rgba { r: ch(parts[0])?, g: ch(parts[1])?, b: ch(parts[2])?, a: alpha });
    }
    let h = parts[0].trim_end_matches("deg").parse::<f64>().ok()?.rem_euclid(360.0);
    let sat = num(parts[1], 1.0)?.clamp(0.0, 1.0);
    let light = num(parts[2], 1.0)?.clamp(0.0, 1.0);
    let c = gpui_kit::hsla((h / 360.0) as f32, sat as f32, light as f32, alpha);
    Some(c.to_rgb())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn friendly_names_and_marks() {
        assert_eq!(friendly_app(Some("com.mitchellh.ghostty")).as_deref(), Some("Ghostty"));
        assert_eq!(friendly_app(Some("org.example.my-cool_app")).as_deref(), Some("My Cool App"));
        let chrome = app_mark(Some("chrome")).unwrap();
        assert_eq!((chrome.name.as_str(), chrome.initial.as_str(), chrome.color), ("Chrome", "C", rgb(0x3B6FD8)));
        let other = app_mark(Some("someapp")).unwrap();
        assert_eq!(other.color, app_mark(Some("someapp")).unwrap().color, "stable");
        assert!(app_mark(None).is_none());
    }

    #[test]
    fn times() {
        let now = Local::now().timestamp_millis();
        assert_eq!(relative_time(now - 30_000, now), "Just now");
        assert_eq!(relative_time(now - 13 * 60_000, now), "13 min ago");
        let old = Local.with_ymd_and_hms(2020, 10, 28, 12, 0, 0).unwrap().timestamp_millis();
        assert_eq!(relative_time(old, now), "28 Oct 2020");
    }

    #[test]
    fn languages_and_urls() {
        assert_eq!(code_language("git status"), Some("bash"));
        assert_eq!(code_language(r#"{"a": [1, {"b": null}]}"#), Some("json"));
        assert_eq!(code_language("fn main() {}"), Some("rust"));
        assert_eq!(code_language("??"), None);
        assert_eq!(split_url("https://www.vercel.com/blog/x?y=1"), Some(("vercel.com".into(), "/blog/x?y=1".into())));
        assert_eq!(file_label(3_565_158, "image/jpeg", "a.jpg"), "3.4 MB · JPEG");
        assert_eq!(file_label(2048, "application/octet-stream", "app.deb"), "2.0 KB · DEB");
    }

    #[test]
    fn colours() {
        assert_eq!(parse_css_color("#E95678"), Some(rgb(0xE95678)));
        assert_eq!(parse_css_color("rgb(255, 0, 0)"), Some(rgb(0xFF0000)));
        assert!(parse_css_color("hsl(120 100% 50%)").is_some());
        assert!(parse_css_color("rgb(1e999 0 0)").is_none());
        assert_eq!(ink_on(rgb(0xFFFFFF)), rgb(0x000000));
        assert_eq!(ink_on(rgb(0x000000)), rgb(0xFFFFFF));
    }
}
