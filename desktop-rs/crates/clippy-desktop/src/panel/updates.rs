//! About's "Check now" and "Check daily": GitHub's latest release, 5 s at most; newer only when
//! it has a build for this system. Daily: 30 s after launch (or turning it on), then every 6 h,
//! only when the last check is over 24 h old. Port of 0.5's `app/update_check.dart`.

use std::cmp::Ordering;

use rows::setting;
use serde::{Deserialize, Serialize};

use super::*;

const RELEASES_API: &str = "https://api.github.com/repos/parth181195/clippy/releases/latest";
const FIRST_AFTER: i64 = 30_000;
const EVERY: i64 = 6 * 60 * 60 * 1000;
const DAY: i64 = 24 * 60 * 60 * 1000;

/// v0.4.2's `UpdateInfo`, stored as JSON in the `update_info` settings row, so either version
/// reads the other's.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub(super) struct UpdateInfo {
    pub ok: bool,
    pub current: String,
    pub latest: Option<String>,
    pub newer: bool,
    pub url: Option<String>,
    pub checked_at: i64,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
}

/// The check's state in the panel.
#[derive(Default)]
pub(super) struct Updates {
    pub last: Option<UpdateInfo>,
    pub checking: bool,
    /// When the daily check next looks; None while it's off.
    next: Option<i64>,
}

impl Updates {
    pub fn load(db: &clippy_core::db::Db) -> Updates {
        Updates { last: setting(db, "update_info").and_then(|s| serde_json::from_str(&s).ok()), ..Default::default() }
    }

    /// Whether the daily check should ask now.
    fn due(&mut self, daily: bool, now: i64) -> bool {
        if !daily {
            self.next = None;
            return false;
        }
        let next = *self.next.get_or_insert(now + FIRST_AFTER);
        if now < next {
            return false;
        }
        self.next = Some(now + EVERY);
        !self.checking && self.last.as_ref().is_none_or(|l| now - l.checked_at > DAY)
    }
}

/// The settings table, read and written by key.
mod rows {
    use clippy_core::db::Db;

    pub fn setting(db: &Db, key: &str) -> Option<String> {
        db.conn().query_row("SELECT value FROM settings WHERE key = ?", [key], |r| r.get(0)).ok()
    }

    pub fn save_setting(db: &Db, key: &str, value: &str) {
        let _ = db.conn().execute("INSERT OR REPLACE INTO settings(key, value) VALUES (?, ?)", [key, value]);
    }
}

fn without_v(tag: &str) -> &str {
    tag.strip_prefix(['v', 'V']).unwrap_or(tag)
}

/// v0.4.2's compare: numeric parts, and a pre-release sorts before its release.
fn compare_semver(a: &str, b: &str) -> Ordering {
    let parse = |v: &str| -> (Vec<i64>, Option<String>) {
        let t = without_v(v.trim()).to_string();
        let (core, pre) = match t.split_once('-') {
            Some((c, p)) => (c.to_string(), Some(p.to_string())),
            None => (t, None),
        };
        (core.split('.').map(|n| n.parse().unwrap_or(0)).collect(), pre)
    };
    let ((x, xp), (y, yp)) = (parse(a), parse(b));
    for i in 0..x.len().max(y.len()) {
        let o = x.get(i).unwrap_or(&0).cmp(y.get(i).unwrap_or(&0));
        if o != Ordering::Equal {
            return o;
        }
    }
    match (xp, yp) {
        (None, None) => Ordering::Equal,
        (None, _) => Ordering::Greater,
        (_, None) => Ordering::Less,
        (Some(p), Some(q)) => p.cmp(&q),
    }
}

/// This system's build among a release's assets.
fn build_suffix() -> &'static str {
    if cfg!(windows) { ".exe" } else { ".deb" }
}

/// GitHub's answer, read. `answer` is (status, body), or why there wasn't one.
fn read_answer(answer: Result<(u16, String), &str>, current: &str, suffix: &str, at: i64) -> UpdateInfo {
    let failed = |error: String| UpdateInfo { current: current.into(), checked_at: at, error: Some(error), ..Default::default() };
    let (status, body) = match answer {
        Ok(a) => a,
        Err(why) => return failed(why.into()),
    };
    if status != 200 {
        return failed(format!("GitHub answered {status}"));
    }
    let Ok(serde_json::Value::Object(m)) = serde_json::from_str(&body) else { return failed("Offline or blocked".into()) };
    let latest = m.get("tag_name").and_then(|v| v.as_str()).map(|t| without_v(t).to_string());
    let built = m
        .get("assets")
        .and_then(|a| a.as_array())
        .is_some_and(|a| a.iter().any(|x| x.get("name").and_then(|n| n.as_str()).is_some_and(|n| n.to_lowercase().ends_with(suffix))));
    UpdateInfo {
        ok: true,
        current: current.into(),
        newer: built && latest.as_deref().is_some_and(|l| compare_semver(l, current) == Ordering::Greater),
        latest,
        url: m.get("html_url").and_then(|v| v.as_str()).map(String::from),
        checked_at: at,
        error: None,
    }
}

/// Where to ask. Isolated runs ask only CLIPPY_UPDATE_URL.
fn api() -> Option<String> {
    match std::env::var("CLIPPY_UPDATE_URL") {
        Ok(u) => Some(u),
        Err(_) if std::env::var("CLIPPY_ISOLATED").as_deref() == Ok("1") => None,
        Err(_) => Some(RELEASES_API.into()),
    }
}

fn ask(url: &str, current: &str) -> Result<(u16, String), &'static str> {
    let res = ureq::AgentBuilder::new()
        .timeout(Duration::from_secs(5))
        .build()
        .get(url)
        .set("User-Agent", &format!("Clippy/{current}"))
        .set("Accept", "application/vnd.github+json")
        .call();
    let why = |text: String| if text.to_lowercase().contains("timed out") { "Timed out" } else { "Offline or blocked" };
    match res {
        Ok(r) => {
            let status = r.status();
            r.into_string().map(|b| (status, b)).map_err(|e| why(e.to_string()))
        }
        Err(ureq::Error::Status(code, _)) => Ok((code, String::new())),
        Err(ureq::Error::Transport(t)) => Err(why(t.to_string())),
    }
}

/// About's line: (text, warn, the page a newer version opens).
pub(super) fn update_status(u: &Updates, now: i64) -> (String, bool, Option<String>) {
    if u.checking {
        return ("Checking…".into(), false, None);
    }
    let Some(l) = &u.last else { return ("Not checked yet".into(), false, None) };
    if !l.ok {
        return (format!("Couldn’t check · {}", l.error.as_deref().unwrap_or("")), true, None);
    }
    if l.newer {
        let url = l.url.clone().unwrap_or_else(|| "https://github.com/parth181195/clippy/releases".into());
        return (format!("Clippy {} is available →", l.latest.as_deref().unwrap_or("")), false, Some(url));
    }
    (format!("Up to date · checked {}", super::sync_ui::ago(l.checked_at, now)), false, None)
}

/// About's phone row: its app's version, and the latest when it's behind.
pub(super) fn phone_app_text(versions: &[Option<String>], last: Option<&UpdateInfo>) -> String {
    let Some(phone) = versions.iter().flatten().next() else {
        return if versions.is_empty() { "not paired" } else { "version not reported" }.into();
    };
    match last.and_then(|l| l.latest.as_ref()) {
        Some(latest) if latest != phone => format!("{phone} → {latest} available"),
        _ => phone.clone(),
    }
}

impl Panel {
    pub(super) fn check_updates(&mut self, cx: &mut Context<Self>) {
        if self.updates.checking {
            return;
        }
        self.updates.checking = true;
        cx.notify();
        let current = env!("CARGO_PKG_VERSION");
        let at = now_ms();
        let task = cx.background_executor().spawn(async move {
            let answer = match api() {
                Some(url) => ask(&url, current),
                None => Err("Offline or blocked"),
            };
            read_answer(answer, current, build_suffix(), at)
        });
        cx.spawn(async move |this, cx| {
            let info = task.await;
            let _ = this.update(cx, |p, cx| {
                p.updates.checking = false;
                if let Ok(json) = serde_json::to_string(&info) {
                    rows::save_setting(&p.db.lock().unwrap(), "update_info", &json);
                }
                p.updates.last = Some(info);
                cx.notify();
            });
        })
        .detach();
    }

    /// Each second: the daily check's clock.
    pub(super) fn tick_updates(&mut self, cx: &mut Context<Self>) {
        if self.updates.due(self.settings.auto_update_check, now_ms()) {
            self.check_updates(cx);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use clippy_core::db::Db;

    fn release(tag: &str, assets: &[&str]) -> Result<(u16, String), &'static str> {
        let assets: Vec<_> = assets.iter().map(|a| serde_json::json!({ "name": a })).collect();
        let url = format!("https://github.com/parth181195/clippy/releases/tag/{tag}");
        Ok((200, serde_json::json!({ "tag_name": tag, "html_url": url, "assets": assets }).to_string()))
    }

    #[test]
    fn versions_compare_as_v0_4_2s() {
        assert_eq!(compare_semver("0.10.0", "0.9.3"), Ordering::Greater);
        assert_eq!(compare_semver("0.5.0", "0.5.0-beta.1"), Ordering::Greater);
        assert_eq!(compare_semver("v0.5.0", "0.5.0"), Ordering::Equal);
        assert_eq!(compare_semver("0.4.2", "0.5.0"), Ordering::Less);
    }

    #[test]
    fn newer_only_with_a_build_for_this_system() {
        let r = read_answer(release("v0.6.0", &["clippy_0.6.0_amd64.deb", "Clippy.Setup.0.6.0.exe"]), "0.5.0", ".exe", 1);
        assert_eq!((r.ok, r.latest.as_deref(), r.newer), (true, Some("0.6.0"), true));
        let r = read_answer(release("v0.6.0", &["clippy_0.6.0_amd64.deb"]), "0.5.0", ".exe", 1);
        assert_eq!((r.ok, r.newer), (true, false));
        assert!(!read_answer(release("v0.5.0", &["a.exe"]), "0.5.0", ".exe", 1).newer);
    }

    #[test]
    fn failures_say_why() {
        let error = |a| read_answer(a, "0.5.0", ".exe", 1).error.unwrap();
        assert_eq!(error(Ok((403, String::new()))), "GitHub answered 403");
        assert_eq!(error(Err("Timed out")), "Timed out");
        assert_eq!(error(Ok((200, "not json".into()))), "Offline or blocked");
    }

    #[test]
    fn the_result_is_v0_4_2s_row_and_reads_back() {
        let info = read_answer(release("v0.6.0", &["a.exe"]), "0.5.0", ".exe", 1234);
        let json = serde_json::to_string(&info).unwrap();
        assert_eq!(
            json,
            r#"{"ok":true,"current":"0.5.0","latest":"0.6.0","newer":true,"url":"https://github.com/parth181195/clippy/releases/tag/v0.6.0","checkedAt":1234}"#
        );
        let db = Db::open_in_memory().unwrap();
        rows::save_setting(&db, "update_info", &json);
        assert_eq!(Updates::load(&db).last, Some(info));
        rows::save_setting(&db, "update_info", "broken");
        assert_eq!(Updates::load(&db).last, None);
    }

    #[test]
    fn daily_waits_30_s_then_looks_every_6_h_for_a_day_old_check() {
        let mut u = Updates::default();
        let t0 = 10 * DAY;
        assert!(!u.due(true, t0));
        assert!(!u.due(true, t0 + 29_000));
        assert!(u.due(true, t0 + 30_000));
        u.last = Some(UpdateInfo { checked_at: t0 + 30_000, ..Default::default() });
        assert!(!u.due(true, t0 + 30_000 + EVERY), "checked 6 h ago");
        assert!(!u.due(true, t0 + 30_000 + 4 * EVERY), "exactly a day");
        assert!(u.due(true, t0 + 30_000 + 5 * EVERY));
        assert!(!u.due(false, t0 + 9 * DAY));
        assert!(!u.due(true, t0 + 9 * DAY), "on again: 30 s first");
    }

    #[test]
    fn about_lines() {
        let mut u = Updates::default();
        assert_eq!(update_status(&u, 0).0, "Not checked yet");
        u.last = Some(read_answer(release("v0.6.0", &["a.exe"]), "0.5.0", ".exe", 1));
        assert_eq!(update_status(&u, 1).0, "Clippy 0.6.0 is available →");
        u.last = Some(read_answer(Err("Timed out"), "0.5.0", ".exe", 1));
        assert_eq!(update_status(&u, 1), ("Couldn’t check · Timed out".into(), true, None));
        u.checking = true;
        assert_eq!(update_status(&u, 1).0, "Checking…");
        let last = read_answer(release("v0.6.0", &[]), "0.5.0", ".exe", 1);
        assert_eq!(phone_app_text(&[], None), "not paired");
        assert_eq!(phone_app_text(&[None], None), "version not reported");
        assert_eq!(phone_app_text(&[Some("0.5.0".into())], Some(&last)), "0.5.0 → 0.6.0 available");
    }

    #[test]
    #[ignore = "asks GitHub"]
    fn live_release() {
        let r = read_answer(ask(RELEASES_API, "0.0.1"), "0.0.1", ".exe", 1);
        assert!(r.ok && r.newer, "{r:?}");
        println!("{r:?}");
    }
}
