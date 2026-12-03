//! The session bus: `io.clippy.App`, which the GNOME extension and the custom shortcuts call, and
//! the extension's own `io.clippy.Shell`. Port of 0.5's `app_service.dart` and `shell_client.dart`;
//! the same contract as Electron v0.4.2's plus TakeScreenshot.

use std::sync::OnceLock;
use std::sync::mpsc::{Sender, channel};
use std::time::Duration;

use anyhow::{Context as _, Result};
use zbus::blocking::Connection;
use zbus::blocking::connection::Builder;
use zbus::fdo::{RequestNameFlags, RequestNameReply};

use super::geometry::Rect;

const PATH: &str = "/io/clippy/App";
const IFACE: &str = "io.clippy.App";

/// What a call asks the app to do. SetFocusedApp and ClipboardChanged never reach it: the platform
/// keeps them.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Call {
    TogglePanel,
    Show,
    Hide,
    PasteLast,
    ToggleIncognito,
    PickColor,
    ScreenSharing(bool),
    OpenCodes,
    TakeScreenshot,
    Quit,
}

struct App {
    calls: Sender<Call>,
}

impl App {
    fn send(&self, name: &str, call: Call) {
        super::log(&format!("dbus {name} called"));
        let _ = self.calls.send(call);
    }
}

#[zbus::interface(name = "io.clippy.App")]
impl App {
    fn toggle_panel(&self) {
        self.send("TogglePanel", Call::TogglePanel);
    }

    fn show(&self) {
        self.send("Show", Call::Show);
    }

    fn hide(&self) {
        self.send("Hide", Call::Hide);
    }

    fn paste_last(&self) {
        self.send("PasteLast", Call::PasteLast);
    }

    fn toggle_incognito(&self) {
        self.send("ToggleIncognito", Call::ToggleIncognito);
    }

    fn set_focused_app(&self, app_id: String) {
        super::focus::push_from_shell(&app_id);
    }

    fn pick_color(&self) {
        self.send("PickColor", Call::PickColor);
    }

    fn clipboard_changed(&self) {
        super::clipboard::clipboard_changed();
    }

    fn set_screen_sharing(&self, on: bool) {
        self.send("SetScreenSharing", Call::ScreenSharing(on));
    }

    fn open_codes(&self) {
        self.send("OpenCodes", Call::OpenCodes);
    }

    fn take_screenshot(&self) {
        self.send("TakeScreenshot", Call::TakeScreenshot);
    }

    /// Answered first, then done, so the caller (the top-bar menu) gets its reply.
    fn quit(&self) {
        super::log("dbus Quit called");
        let calls = self.calls.clone();
        std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(50));
            let _ = calls.send(Call::Quit);
        });
    }
}

static BUS: OnceLock<Connection> = OnceLock::new();

/// The session bus connection, once the name is claimed.
pub fn session() -> Option<&'static Connection> {
    BUS.get()
}

pub enum Claim {
    Ours,
    /// Another Clippy (Rust, Flutter or Electron) has the profile: this one must leave without
    /// touching its database.
    Taken,
}

/// Claims `name`. Already taken, and not a `hidden` (login) start: the running one is asked to show
/// its panel.
pub fn claim(name: &str, hidden: bool, calls: Sender<Call>) -> Result<Claim> {
    let conn = Builder::session()
        .and_then(|b| b.method_timeout(Duration::from_secs(5)).serve_at(PATH, App { calls }))
        .and_then(|b| b.build())
        .context("no session bus")?;
    match conn.request_name_with_flags(name, RequestNameFlags::DoNotQueue.into()) {
        Ok(RequestNameReply::PrimaryOwner | RequestNameReply::AlreadyOwner) => {
            let _ = BUS.set(conn);
            return Ok(Claim::Ours);
        }
        Ok(_) | Err(zbus::Error::NameTaken) => {}
        Err(e) => return Err(e).context("claiming the bus name"),
    }
    if !hidden {
        let (name, done) = (name.to_string(), channel::<()>());
        std::thread::spawn(move || {
            let _ = conn.call_method(Some(name.as_str()), PATH, Some(IFACE), "Show", &());
            let _ = done.0.send(());
        });
        let _ = done.1.recv_timeout(Duration::from_secs(2));
    }
    Ok(Claim::Taken)
}

/// Runs `start` while listening for `signal` from `path`: its first message, within `timeout`.
pub fn signal_after(
    conn: &Connection,
    dest: &str,
    path: &str,
    iface: &str,
    signal: &str,
    timeout: Duration,
    start: impl FnOnce(&Connection) -> zbus::Result<()>,
) -> Option<zbus::Message> {
    let rule = zbus::MatchRule::builder()
        .msg_type(zbus::message::Type::Signal)
        .sender(dest)
        .and_then(|r| r.path(path))
        .and_then(|r| r.interface(iface))
        .and_then(|r| r.member(signal))
        .ok()?
        .build();
    let mut signals = zbus::blocking::MessageIterator::for_match_rule(rule, conn, None).ok()?;
    start(conn).ok()?;
    let (tx, rx) = channel();
    std::thread::spawn(move || {
        if let Some(Ok(m)) = signals.next() {
            let _ = tx.send(m);
        }
    });
    rx.recv_timeout(timeout).ok()
}

/// `f` on its own thread, for at most `timeout`: the bus has one timeout for all its calls.
fn within<T: Send + 'static>(timeout: Duration, f: impl FnOnce(&Connection) -> zbus::Result<T> + Send + 'static) -> Option<T> {
    let conn = session()?.clone();
    let (tx, rx) = channel();
    std::thread::spawn(move || {
        let _ = tx.send(f(&conn).ok());
    });
    rx.recv_timeout(timeout).ok().flatten()
}

fn shell_call<B: serde::Serialize + zbus::zvariant::DynamicType>(conn: &Connection, method: &str, body: &B) -> zbus::Result<zbus::Message> {
    conn.call_method(Some("io.clippy.Shell"), "/io/clippy/Shell", Some("io.clippy.Shell"), method, body)
}

/// The monitor under the pointer, as the Shell sees it. None on any error: no extension, an older
/// one, or no answer in time.
pub fn pointer_monitor(timeout: Duration) -> Option<Rect> {
    let (x, y, w, h) = within(timeout, |c| shell_call(c, "PointerMonitor", &())?.body().deserialize::<(i32, i32, i32, i32)>())?;
    (w > 0 && h > 0).then_some(Rect::new(x, y, w, h))
}

/// Presses Ctrl+V (Ctrl+Shift+V when `shifted`) through the Shell's virtual keyboard. False if the
/// extension isn't there or doesn't answer in time.
pub fn paste_chord(shifted: bool) -> bool {
    within(Duration::from_millis(800), move |c| shell_call(c, "PasteChord", &(shifted,)).map(|_| ())).is_some()
}
