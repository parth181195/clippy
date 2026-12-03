//! GNOME's own pickers through the XDG desktop portal: a colour, and a screenshot. Ports of 0.5's
//! `portal_request.dart`, `colour_picker.dart` and `shot/portal_shots.dart`.

use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::atomic::{AtomicU32, Ordering};
use std::time::Duration;

use anyhow::Result;
use zbus::zvariant::{OwnedValue, Structure, Value};

use super::bus;

const PORTAL: &str = "org.freedesktop.portal.Desktop";
const PATH: &str = "/org/freedesktop/portal/desktop";
const REQUEST: &str = "org.freedesktop.portal.Request";
const SCREENSHOT: &str = "org.freedesktop.portal.Screenshot";

/// 0 is success, 1 cancelled, 2 ended otherwise; and what it gave.
type Answer = (u32, HashMap<String, OwnedValue>);

/// One round trip: the call, then its Request's Response, listened for from before the call. None
/// when there's no portal, or no answer in time (then the Request is closed).
fn request(method: &str, mut options: HashMap<&str, Value<'_>>, timeout: Duration) -> Option<Answer> {
    static CALLS: AtomicU32 = AtomicU32::new(0);
    let conn = bus::session()?;
    let token = format!("clippy{}_{}", std::process::id(), CALLS.fetch_add(1, Ordering::Relaxed));
    let sender = conn.unique_name()?.trim_start_matches(':').replace('.', "_");
    let handle = format!("/org/freedesktop/portal/desktop/request/{sender}/{token}");
    options.insert("handle_token", Value::from(token));
    let mut asked = false;
    let response = bus::signal_after(conn, PORTAL, &handle, REQUEST, "Response", timeout, |c| {
        c.call_method(Some(PORTAL), PATH, Some(SCREENSHOT), method, &("", options))?;
        asked = true;
        Ok(())
    });
    match response {
        Some(m) => m.body().deserialize().ok(),
        None => {
            if asked {
                let _ = conn.call_method(Some(PORTAL), handle.as_str(), Some(REQUEST), "Close", &());
            }
            super::log(&format!("portal {method}: {}", if asked { "no answer" } else { "no portal" }));
            None
        }
    }
}

/// GNOME's loupe. None when cancelled, unanswered, or when there's no portal.
pub fn pick_colour(timeout: Duration) -> Result<Option<(u8, u8, u8)>> {
    let Some((0, results)) = request("PickColor", HashMap::new(), timeout) else { return Ok(None) };
    Ok(results.get("color").and_then(rgb))
}

fn rgb(v: &OwnedValue) -> Option<(u8, u8, u8)> {
    let s: &Structure = v.downcast_ref().ok()?;
    let channel = |i: usize| Some((f64::try_from(s.fields().get(i)?).ok()? * 255.0).round().clamp(0.0, 255.0) as u8);
    Some((channel(0)?, channel(1)?, channel(2)?))
}

pub enum Shot {
    /// GNOME's file, in ~/Pictures/Screenshots; the same shot is on the clipboard, or soon is.
    Taken(PathBuf),
    Cancelled,
    Failed(&'static str),
}

/// GNOME's own screenshot picker.
pub fn take_screenshot(timeout: Duration) -> Shot {
    let options = HashMap::from([("interactive", Value::from(true)), ("modal", Value::from(true))]);
    match request("Screenshot", options, timeout) {
        None => Shot::Failed("Screenshots need the desktop portal"),
        Some((1, _)) => Shot::Cancelled,
        Some((0, results)) => {
            let uri = results.get("uri").and_then(|v| v.downcast_ref::<&str>().ok());
            uri.and_then(file_path).map_or(Shot::Failed("Couldn’t open the screenshot"), Shot::Taken)
        }
        Some(_) => Shot::Failed("Couldn’t open the screenshot"),
    }
}

/// `file:///home/a/Screenshot%20From.png` → its path.
fn file_path(uri: &str) -> Option<PathBuf> {
    use std::os::unix::ffi::OsStringExt as _;
    let rest = uri.strip_prefix("file://")?;
    let path = rest.get(rest.find('/')?..)?.as_bytes();
    let (mut out, mut i) = (Vec::with_capacity(path.len()), 0);
    while i < path.len() {
        if path[i] == b'%' {
            let hex = std::str::from_utf8(path.get(i + 1..i + 3)?).ok()?;
            out.push(u8::from_str_radix(hex, 16).ok()?);
            i += 3;
        } else {
            out.push(path[i]);
            i += 1;
        }
    }
    Some(PathBuf::from(std::ffi::OsString::from_vec(out)))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn uris_and_colours() {
        assert_eq!(file_path("file:///a/Screenshot%20From%20%C3%A9.png").unwrap(), PathBuf::from("/a/Screenshot From é.png"));
        assert_eq!(file_path("https://example.com/x.png"), None);
        assert_eq!(file_path("file:///a/%zz"), None);
        let v = OwnedValue::try_from(Value::from((1.0f64, 0.3373f64, 0.0f64))).unwrap();
        assert_eq!(rgb(&v), Some((255, 86, 0)));
    }
}
