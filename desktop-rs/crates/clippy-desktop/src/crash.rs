//! Crash reports to Sentry: panics only, as an envelope over one POST each, on by default and the
//! switch read live. Port of 0.5's `app/crash_reports.dart`. The message is its first line, cut
//! and redacted: never clip content, a code or a token. At most one report per place and 20 a
//! launch. Only a stable build (see `profile`) sends to Sentry; any other
//! sends nothing unless `CLIPPY_SENTRY_URL` says where.

use std::backtrace::Backtrace;
use std::collections::HashSet;
use std::panic::PanicHookInfo;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Mutex, OnceLock};
use std::time::Duration;

use clippy_core::secret::looks_secret;
use regex::{Captures, Regex};
use serde_json::{Value, json};

/// v0.4.2's DSN: a write-only ingest key, safe to embed.
const KEY: &str = "f59125871e02e25184c68539abe30149";
const URL: &str = "https://o4511466706567168.ingest.de.sentry.io/api/4511466713514064/envelope/";
const MAX_PER_LAUNCH: usize = 20;

static ENABLED: AtomicBool = AtomicBool::new(false);

/// Settings' switch.
pub fn set_enabled(on: bool) {
    ENABLED.store(on, Ordering::Relaxed);
}

/// Where reports go, if anywhere.
fn target(packaged: bool, custom: Option<String>) -> Option<String> {
    custom.or_else(|| packaged.then(|| URL.to_string()))
}

/// Reports panics from here on; they still print as before.
pub fn install(on: bool) {
    set_enabled(on);
    let packaged = crate::profile::CHANNEL == crate::profile::Channel::Stable && !crate::profile::isolated();
    let Some(url) = target(packaged, std::env::var("CLIPPY_SENTRY_URL").ok()) else { return };
    let seen = Mutex::new(HashSet::new());
    let before = std::panic::take_hook();
    std::panic::set_hook(Box::new(move |info| {
        before(info);
        if !ENABLED.load(Ordering::Relaxed) || !first(&seen, info) {
            return;
        }
        let message = payload(info);
        let trace = Backtrace::force_capture().to_string();
        // The process may be about to end, so this waits for the POST: 5 s at most.
        if let Err(e) = post(&url, &envelope(&message, &trace)) {
            eprintln!("clippy: crash report not sent: {e}");
        }
    }));
}

fn first(seen: &Mutex<HashSet<String>>, info: &PanicHookInfo) -> bool {
    let place = info.location().map(|l| l.to_string()).unwrap_or_default();
    let mut seen = seen.lock().unwrap_or_else(|e| e.into_inner());
    seen.len() < MAX_PER_LAUNCH && seen.insert(place)
}

fn payload(info: &PanicHookInfo) -> String {
    let p = info.payload();
    p.downcast_ref::<&str>().map(|s| s.to_string()).or_else(|| p.downcast_ref::<String>().cloned()).unwrap_or_default()
}

fn home() -> Option<String> {
    std::env::var("USERPROFILE").or_else(|_| std::env::var("HOME")).ok().filter(|h| h.len() > 1)
}

/// The home folder as `~`, whichever way its slashes go and whatever its case.
fn hide_home(text: &str, home: Option<&str>) -> String {
    let Some(home) = home else { return text.to_string() };
    let parts: Vec<String> = home.split(['/', '\\']).map(regex::escape).collect();
    match Regex::new(&format!("(?i){}", parts.join(r"[/\\]+"))) {
        Ok(re) => re.replace_all(text, "~").into_owned(),
        Err(_) => text.to_string(),
    }
}

struct Rules {
    otpauth: Regex,
    query: Regex,
    base32: Regex,
    digits: Regex,
    /// What Rust itself quotes from a value: `Debug` strings, and the text of a bad slice.
    quoted: Regex,
    sliced: Regex,
    word: Regex,
}

fn rules() -> &'static Rules {
    static RULES: OnceLock<Rules> = OnceLock::new();
    RULES.get_or_init(|| {
        let re = |s: &str| Regex::new(s).expect("a fixed pattern");
        Rules {
            otpauth: re(r"(?i)otpauth://\S*"),
            query: re(r"(?i)((?:secret|token|key|password|code)=)[^&\s]+"),
            base32: re(r"(^|[^A-Za-z0-9])[A-Z2-7]{16,}=*($|[^A-Za-z0-9])"),
            digits: re(r"(^|[^\w.])\d{6,8}($|[^\w.])"),
            quoted: re(r#"".*("|$)"#),
            sliced: re(r"( of |slicing |inside )[`'].*$"),
            word: re(r"\S+"),
        }
    })
}

/// The first line with anything that could be the person's replaced, then at most 200 characters:
/// redacted first, so no token's start survives the cut.
fn redact(message: &str, home: Option<&str>) -> String {
    let r = rules();
    let s = message.lines().next().unwrap_or_default();
    let s = r.otpauth.replace_all(s, "[redacted]");
    let s = r.query.replace_all(&s, "${1}[redacted]");
    let s = r.sliced.replace_all(&s, "${1}[redacted]");
    let mut s = r.quoted.replace_all(&s, "[redacted]").into_owned();
    // Twice: neighbours share the character between them.
    for _ in 0..2 {
        s = r.base32.replace_all(&s, "${1}[redacted]${2}").into_owned();
        s = r.digits.replace_all(&s, "${1}[redacted]${2}").into_owned();
    }
    let s = r.word.replace_all(&s, |m: &Captures| {
        let w = &m[0];
        let bare = w.trim_start_matches(['"', '\'', '(', '[', '`']).trim_end_matches(['"', '\'', ')', ']', ',', '.', ':', ';', '`']);
        if looks_secret(bare) { "[redacted]".to_string() } else { w.to_string() }
    });
    hide_home(&s, home).chars().take(200).collect()
}

/// A Rust backtrace as Sentry frames, oldest first, without the panic machinery at its end.
fn frames(trace: &str, home: Option<&str>) -> Vec<Value> {
    let mut out: Vec<(String, Option<(String, u32)>)> = Vec::new();
    for line in trace.lines().map(str::trim) {
        if let Some(at) = line.strip_prefix("at ") {
            // "file:line:column", or "file:line".
            let mut rest = at;
            let mut row = None;
            while let Some((file, n)) = rest.rsplit_once(':')
                && let Ok(n) = n.parse::<u32>()
            {
                (rest, row) = (file, Some(n));
            }
            if let (Some(last), Some(row)) = (out.last_mut(), row) {
                last.1 = Some((hide_home(rest, home), row));
            }
        } else if let Some((n, function)) = line.split_once(": ")
            && n.parse::<u32>().is_ok()
        {
            out.push((function.to_string(), None));
        }
    }
    // The hook's own frames come first, then the machinery that called it, then what panicked.
    let starts = |f: &str| f.starts_with("std::panicking::") || f.starts_with("core::panicking::") || f.contains("rust_panic");
    let machinery = |f: &str| {
        (starts(f) && !f.contains("catch_unwind"))
            || ["std::sys::backtrace::", "core::option::", "core::result::", "core::str::slice_error", "core::ops::function::", "rust_begin_unwind"].iter().any(|p| f.starts_with(p))
    };
    if let Some(from) = out.iter().position(|(f, _)| starts(f)) {
        let n = out[from..].iter().take_while(|(f, _)| machinery(f)).count();
        out.drain(..from + n);
    }
    out.reverse();
    out.into_iter()
        .map(|(function, at)| {
            let in_app = function.trim_start_matches('<').starts_with("clippy");
            match at {
                Some((file, row)) => json!({ "function": function, "filename": file, "lineno": row, "in_app": in_app }),
                None => json!({ "function": function, "in_app": in_app }),
            }
        })
        .collect()
}

fn envelope(message: &str, trace: &str) -> String {
    let home = home();
    let mut id = [0u8; 16];
    let seed = chrono::Utc::now().timestamp_nanos_opt().unwrap_or_default();
    id.copy_from_slice(&<sha2::Sha256 as sha2::Digest>::digest(format!("{seed}/{}/{message}", std::process::id()))[..16]);
    let id = hex::encode(id);
    let at = chrono::Utc::now().to_rfc3339_opts(chrono::SecondsFormat::Millis, true);
    let version = env!("CARGO_PKG_VERSION");
    let event = json!({
        "event_id": id,
        "timestamp": at,
        "platform": "native",
        "level": "error",
        "release": format!("clippy@{version}"),
        "environment": if cfg!(debug_assertions) { "development" } else { "production" },
        "contexts": { "os": { "name": if cfg!(windows) { "Windows" } else { "Linux" } } },
        "sdk": { "name": "clippy.rust", "version": version },
        "exception": { "values": [{
            "type": "panic",
            "value": redact(message, home.as_deref()),
            "stacktrace": { "frames": frames(trace, home.as_deref()) },
        }] },
    });
    format!("{}\n{}\n{event}\n", json!({ "event_id": id, "sent_at": at }), json!({ "type": "event", "content_type": "application/json" }))
}

/// One POST, 5 s at most in all. The error never quotes what was sent.
fn post(url: &str, body: &str) -> Result<(), String> {
    let auth = format!("Sentry sentry_version=7, sentry_key={KEY}, sentry_client=clippy-rust/{}", env!("CARGO_PKG_VERSION"));
    let sent = ureq::AgentBuilder::new()
        .redirects(0)
        .timeout(Duration::from_secs(5))
        .build()
        .post(url)
        .set("content-type", "application/x-sentry-envelope")
        .set("x-sentry-auth", &auth)
        .send_string(body);
    match sent {
        Ok(_) => Ok(()),
        Err(ureq::Error::Status(code, _)) => Err(format!("HTTP {code}")),
        Err(ureq::Error::Transport(t)) => Err(t.kind().to_string()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn red(s: &str) -> String {
        redact(s, None)
    }

    #[test]
    fn only_a_packaged_build_or_an_address_sends() {
        assert_eq!(target(false, None), None);
        assert_eq!(target(true, None).as_deref(), Some(URL));
        assert_eq!(target(true, Some("http://127.0.0.1/".into())).as_deref(), Some("http://127.0.0.1/"));
    }

    #[test]
    fn never_what_was_copied() {
        assert_eq!(red("bad thing\nmy secret clip text"), "bad thing");
        assert_eq!(red("Bad value 'ghp_aB3dE5fG7hJ9kL1mN2pQ4rS6tU8vW0xY2zA4' for key"), "Bad value [redacted] for key");
        assert_eq!(red("code 492817 did not match"), "code [redacted] did not match");
        assert_eq!(red("492817 492818 492819"), "[redacted] [redacted] [redacted]");
        assert_eq!(red("secret JBSWY3DPEHPK3PXP rejected"), "secret [redacted] rejected");
        assert_eq!(red("bad otpauth://totp/Acme:me?secret=JBSWY3DPEHPK3PXP&issuer=Acme here"), "bad [redacted] here");
        assert_eq!(red("GET https://x.io/a?token=abc123&b=1 failed"), "GET https://x.io/a?token=[redacted]&b=1 failed");
        assert_eq!(red(&"x".repeat(300)).len(), 200);
        assert!(!red(&format!("{} ghp_aB3dE5fG7hJ9kL1mN2pQ4rS6tU8vW0xY2zA4", "x".repeat(195))).contains("ghp_"));
    }

    #[test]
    fn nor_what_rust_quotes_from_it() {
        // As older Rust put it, too.
        assert_eq!(red("byte index 1 is out of bounds of `dear diary`"), "byte index 1 is out of bounds of [redacted]");
        let text = String::from("dear diary é, today");
        for panics in [
            Box::new({
                let t = text.clone();
                move || t[..12].len()
            }) as Box<dyn FnOnce() -> usize + std::panic::UnwindSafe>,
            Box::new({
                let t = text.clone();
                move || t[3..999].len()
            }),
            Box::new({
                let t = text.clone();
                #[allow(clippy::reversed_empty_ranges)]
                move || t[5..2].len()
            }),
            Box::new({
                let t = text.clone();
                move || Err::<usize, String>(t).unwrap()
            }),
        ] {
            let e = std::panic::catch_unwind(panics).unwrap_err();
            let said = e.downcast_ref::<String>().cloned().unwrap_or_default();
            let sent = red(&said);
            assert!(!sent.contains("diary") && !sent.contains("dear") && !sent.contains('é'), "{sent}");
        }
    }

    #[test]
    fn the_home_folder_is_hidden() {
        let home = Some(r"C:\Users\me");
        assert_eq!(redact(r"no file c:\users\me\x.db", home), r"no file ~\x.db");
        assert_eq!(redact("no file C:/Users/me/x.db", home), "no file ~/x.db");
    }

    #[test]
    fn frames_are_oldest_first_without_the_machinery() {
        let trace = "   0: clippy::crash::install::{{closure}}\n             at C:\\Users\\me\\p\\crash.rs:40:21\n   1: std::panicking::rust_panic_with_hook\n   2: core::panicking::panic_fmt\n   3: core::option::unwrap_failed\n   4: clippy::panel::Panel::paste\n             at C:\\Users\\me\\p\\panel.rs:12:5\n   5: clippy::main\n   6: std::panicking::catch_unwind\n             at /rustc/x/panicking.rs:9\n";
        let f = frames(trace, Some(r"C:\Users\me"));
        let names: Vec<&str> = f.iter().map(|x| x["function"].as_str().unwrap()).collect();
        assert_eq!(names, ["std::panicking::catch_unwind", "clippy::main", "clippy::panel::Panel::paste"]);
        assert_eq!(f[2]["filename"], r"~\p\panel.rs");
        assert_eq!((&f[0]["filename"], &f[0]["lineno"]), (&json!("/rustc/x/panicking.rs"), &json!(9)));
        assert_eq!(f[2]["lineno"], 12);
        assert_eq!((&f[2]["in_app"], &f[0]["in_app"]), (&json!(true), &json!(false)));
    }

    #[test]
    fn an_envelope_is_three_lines() {
        let e = envelope("oh no", "");
        let lines: Vec<Value> = e.lines().map(|l| serde_json::from_str(l).unwrap()).collect();
        assert_eq!(lines.len(), 3);
        assert_eq!(lines[0]["event_id"], lines[2]["event_id"]);
        assert_eq!(lines[2]["event_id"].as_str().unwrap().len(), 32);
        assert_eq!(lines[2]["exception"]["values"][0]["value"], "oh no");
        assert_eq!(lines[1]["type"], "event");
    }
}
