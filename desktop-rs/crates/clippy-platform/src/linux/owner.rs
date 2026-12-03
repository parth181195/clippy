//! What Clippy puts on the clipboard: it owns the X selection and hands the data out, from a thread
//! of its own. While this window owns the clipboard the data is ours, and capture never reads it.

use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};

use anyhow::{Context as _, Result, bail};
use x11rb::connection::Connection;
use x11rb::protocol::Event;
use x11rb::protocol::xproto::{
    Atom, AtomEnum, ChangeWindowAttributesAux, ConnectionExt as _, CreateWindowAux, EventMask, PropMode, Property, SELECTION_NOTIFY_EVENT,
    SelectionNotifyEvent, SelectionRequestEvent, Window, WindowClass,
};
use x11rb::rust_connection::RustConnection;
use x11rb::wrapper::ConnectionExt as _;

use super::selection::Atoms;

/// Handed over in pieces above this: every X11 app reads it so, and no one request is huge.
const PIECE: usize = 256 * 1024;

pub enum Payload {
    Text(String),
    Png(Vec<u8>),
    Files(Vec<PathBuf>),
}

/// The bytes for one target, with the type they're marked as.
type Data = (Atom, Arc<Vec<u8>>);

struct Owner {
    conn: RustConnection,
    window: Window,
    atoms: Atoms,
    /// Each target we offer; empty when someone else has the clipboard.
    offers: Mutex<Vec<(Atom, Data)>>,
}

/// A transfer in pieces: what's left, and when it last moved.
struct Sending {
    data: Data,
    at: usize,
    moved: Instant,
}

fn owner() -> Result<&'static Owner> {
    static OWNER: OnceLock<Option<Owner>> = OnceLock::new();
    let opened = OWNER.get_or_init(|| Owner::open().inspect_err(|e| eprintln!("clippy: clipboard: {e:#}")).ok()).as_ref();
    let owner = opened.context("no X clipboard")?;
    static SERVING: OnceLock<()> = OnceLock::new();
    SERVING.get_or_init(|| {
        let _ = std::thread::Builder::new().name("clipboard-owner".into()).spawn(|| owner.serve());
    });
    Ok(owner)
}

/// Puts `payload` on the clipboard.
pub fn write(payload: Payload) -> Result<()> {
    owner()?.write(payload)
}

/// Clippy's own text, when `window` is the owner that holds it.
pub fn own_text() -> Option<String> {
    let o = owner().ok()?;
    let offers = o.offers.lock().unwrap();
    let (_, (_, bytes)) = offers.iter().find(|(t, _)| *t == o.atoms.UTF8_STRING)?;
    String::from_utf8(bytes.to_vec()).ok()
}

/// The window that owns the clipboard when Clippy does.
pub fn window() -> Option<Window> {
    owner().ok().map(|o| o.window)
}

impl Owner {
    fn open() -> Result<Owner> {
        let (conn, screen) = RustConnection::connect(None)?;
        let root = conn.setup().roots[screen].root;
        let atoms = Atoms::new(&conn)?.reply()?;
        let window = conn.generate_id()?;
        conn.create_window(0, window, root, 0, 0, 1, 1, 0, WindowClass::INPUT_ONLY, x11rb::COPY_FROM_PARENT, &CreateWindowAux::new())?;
        conn.flush()?;
        Ok(Owner { conn, window, atoms, offers: Mutex::new(Vec::new()) })
    }

    fn write(&self, payload: Payload) -> Result<()> {
        let a = &self.atoms;
        let string = Atom::from(AtomEnum::STRING);
        let mut offers = Vec::new();
        match payload {
            Payload::Text(text) => {
                let latin1 = text.chars().map(|c| u8::try_from(c).unwrap_or(b'?')).collect();
                let utf8 = Arc::new(text.into_bytes());
                for t in [a.PLAIN_UTF8, a.UTF8_STRING, a.PLAIN] {
                    offers.push((t, (t, utf8.clone())));
                }
                offers.push((a.TEXT, (a.UTF8_STRING, utf8)));
                offers.push((string, (string, Arc::new(latin1))));
            }
            Payload::Png(png) => offers.push((a.PNG, (a.PNG, Arc::new(png)))),
            Payload::Files(paths) => {
                let uris: Vec<String> = paths.iter().map(|p| file_uri(p)).collect();
                let list = uris.iter().map(|u| format!("{u}\r\n")).collect::<String>();
                offers.push((a.URI_LIST, (a.URI_LIST, Arc::new(list.into_bytes()))));
                offers.push((a.GNOME_FILES, (a.GNOME_FILES, Arc::new(format!("copy\n{}", uris.join("\n")).into_bytes()))));
                let plain = paths.iter().map(|p| p.to_string_lossy()).collect::<Vec<_>>().join("\n");
                let plain = Arc::new(plain.into_bytes());
                offers.push((a.PLAIN_UTF8, (a.PLAIN_UTF8, plain.clone())));
                offers.push((a.UTF8_STRING, (a.UTF8_STRING, plain)));
            }
        }
        let time = super::x11::x().context("no X server")?.server_time()?;
        // The offers are ours to give from the moment we own it; held until then, so a first
        // request waits for them.
        let mut held = self.offers.lock().unwrap();
        self.conn.set_selection_owner(self.window, a.CLIPBOARD, time)?;
        if self.conn.get_selection_owner(a.CLIPBOARD)?.reply()?.owner != self.window {
            bail!("another app has the clipboard");
        }
        *held = offers;
        Ok(())
    }

    fn serve(&self) {
        let mut sending: HashMap<(Window, Atom), Sending> = HashMap::new();
        loop {
            let ev = match self.conn.wait_for_event() {
                Ok(ev) => ev,
                Err(e) => return eprintln!("clippy: clipboard: {e}"),
            };
            // An app that's gone mid-request shows up as an error event: nothing to do.
            let done = match ev {
                Event::SelectionRequest(e) => self.answer(&e, &mut sending),
                Event::PropertyNotify(e) if e.state == Property::DELETE => self.next_piece(e.window, e.atom, &mut sending),
                Event::SelectionClear(e) if e.selection == self.atoms.CLIPBOARD => {
                    // Ours again already, when it's a write right after someone else's.
                    let mut held = self.offers.lock().unwrap();
                    let ours = self.conn.get_selection_owner(self.atoms.CLIPBOARD).ok().and_then(|c| c.reply().ok());
                    if ours.is_none_or(|r| r.owner != self.window) {
                        held.clear();
                    }
                    Ok(())
                }
                _ => Ok(()),
            };
            if let Err(e) = done {
                eprintln!("clippy: clipboard: {e:#}");
            }
            sending.retain(|_, s| s.moved.elapsed() < Duration::from_secs(30));
        }
    }

    fn answer(&self, e: &SelectionRequestEvent, sending: &mut HashMap<(Window, Atom), Sending>) -> Result<()> {
        // ICCCM: an old client leaves the property out and means the target.
        let property = if e.property == x11rb::NONE { e.target } else { e.property };
        let given = if e.target == self.atoms.MULTIPLE { self.give_many(e, property, sending)? } else { self.give(e, e.target, property, sending)? };
        let notify = SelectionNotifyEvent {
            response_type: SELECTION_NOTIFY_EVENT,
            sequence: 0,
            time: e.time,
            requestor: e.requestor,
            selection: e.selection,
            target: e.target,
            property: if given { property } else { x11rb::NONE },
        };
        self.conn.send_event(false, e.requestor, EventMask::NO_EVENT, notify)?;
        self.conn.flush()?;
        Ok(())
    }

    /// Pairs of (target, property) from the requestor's property; a pair we can't give is marked so.
    fn give_many(&self, e: &SelectionRequestEvent, property: Atom, sending: &mut HashMap<(Window, Atom), Sending>) -> Result<bool> {
        let asked = self.conn.get_property(false, e.requestor, property, AtomEnum::ANY, 0, 1024)?.reply()?;
        let Some(pairs) = asked.value32().map(|v| v.collect::<Vec<_>>()) else { return Ok(false) };
        let mut out = pairs.clone();
        for (i, pair) in pairs.chunks_exact(2).enumerate() {
            if !self.give(e, pair[0], pair[1], sending)? {
                out[2 * i + 1] = x11rb::NONE;
            }
        }
        self.conn.change_property32(PropMode::REPLACE, e.requestor, property, asked.type_, &out)?;
        Ok(true)
    }

    fn give(&self, e: &SelectionRequestEvent, target: Atom, property: Atom, sending: &mut HashMap<(Window, Atom), Sending>) -> Result<bool> {
        let a = &self.atoms;
        let offers = self.offers.lock().unwrap();
        if offers.is_empty() {
            return Ok(false);
        }
        if target == a.TARGETS {
            let mut list = vec![a.TARGETS, a.TIMESTAMP, a.MULTIPLE];
            list.extend(offers.iter().map(|(t, _)| *t));
            self.conn.change_property32(PropMode::REPLACE, e.requestor, property, AtomEnum::ATOM, &list)?;
            return Ok(true);
        }
        let Some((_, data)) = offers.iter().find(|(t, _)| *t == target) else { return Ok(false) };
        let data = data.clone();
        drop(offers);
        if data.1.len() <= PIECE {
            self.conn.change_property8(PropMode::REPLACE, e.requestor, property, data.0, &data.1)?;
            return Ok(true);
        }
        self.conn.change_window_attributes(e.requestor, &ChangeWindowAttributesAux::new().event_mask(EventMask::PROPERTY_CHANGE))?;
        self.conn.change_property32(PropMode::REPLACE, e.requestor, property, a.INCR, &[data.1.len() as u32])?;
        sending.insert((e.requestor, property), Sending { data, at: 0, moved: Instant::now() });
        Ok(true)
    }

    /// The last piece was taken: the next one, or the empty one that ends it.
    fn next_piece(&self, window: Window, property: Atom, sending: &mut HashMap<(Window, Atom), Sending>) -> Result<()> {
        let Some(s) = sending.get_mut(&(window, property)) else { return Ok(()) };
        let end = s.data.1.len().min(s.at + PIECE);
        self.conn.change_property8(PropMode::REPLACE, window, property, s.data.0, &s.data.1[s.at..end])?;
        let last = s.at == end;
        s.at = end;
        s.moved = Instant::now();
        if last {
            sending.remove(&(window, property));
            if !sending.keys().any(|(w, _)| *w == window) {
                self.conn.change_window_attributes(window, &ChangeWindowAttributesAux::new().event_mask(EventMask::NO_EVENT))?;
            }
        }
        self.conn.flush()?;
        Ok(())
    }
}

/// `file:///…`, with everything outside RFC 3986's unreserved set escaped.
pub fn file_uri(path: &std::path::Path) -> String {
    use std::os::unix::ffi::OsStrExt as _;
    let mut out = String::from("file://");
    for &b in path.as_os_str().as_bytes() {
        if b.is_ascii_alphanumeric() || b"/-._~".contains(&b) {
            out.push(b.into());
        } else {
            out.push_str(&format!("%{b:02X}"));
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn file_uris_are_escaped() {
        assert_eq!(file_uri("/tmp/a b/é#1.png".as_ref()), "file:///tmp/a%20b/%C3%A9%231.png");
    }
}
