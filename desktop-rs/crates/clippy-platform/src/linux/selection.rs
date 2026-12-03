//! Reading the X clipboard: one conversion at a time, each with a deadline, large ones in pieces
//! (INCR).

use std::os::fd::{AsFd, BorrowedFd};
use std::time::{Duration, Instant};

use anyhow::{Result, anyhow};
use rustix::event::{PollFd, PollFlags, Timespec, poll};
use x11rb::connection::Connection;
use x11rb::protocol::Event;
use x11rb::protocol::xfixes::{ConnectionExt as _, SelectionEventMask};
use x11rb::protocol::xproto::{
    Atom, AtomEnum, ConnectionExt as _, CreateWindowAux, EventMask, Property, Window, WindowClass,
};
use x11rb::rust_connection::RustConnection;

x11rb::atom_manager! {
    pub Atoms: AtomsCookie {
        CLIPBOARD,
        TARGETS,
        TIMESTAMP,
        MULTIPLE,
        INCR,
        UTF8_STRING,
        TEXT,
        PLAIN_UTF8: b"text/plain;charset=utf-8",
        PLAIN: b"text/plain",
        PNG: b"image/png",
        JPEG: b"image/jpeg",
        WEBP: b"image/webp",
        GIF: b"image/gif",
        BMP: b"image/bmp",
        URI_LIST: b"text/uri-list",
        GNOME_FILES: b"x-special/gnome-copied-files",
        SENSITIVE: b"x-kde-passwordManagerHint",
        CLIPPY_READ_0,
        CLIPPY_READ_1,
        CLIPPY_READ_2,
        CLIPPY_READ_3,
    }
}

pub const CALL_TIMEOUT: Duration = Duration::from_secs(5);
pub const IMAGE_TIMEOUT: Duration = Duration::from_secs(15);

/// Why a conversion gave nothing.
pub enum Miss {
    /// The owner doesn't have it.
    Refused,
    /// The owner never finished answering.
    TimedOut,
    /// Someone else took the clipboard meanwhile.
    Superseded,
    Broken(anyhow::Error),
}

impl<E: Into<anyhow::Error>> From<E> for Miss {
    fn from(e: E) -> Miss {
        Miss::Broken(e.into())
    }
}

pub struct Reader {
    conn: RustConnection,
    window: Window,
    pub atoms: Atoms,
    /// A slow owner may still be writing an abandoned answer: the next one goes elsewhere.
    turn: usize,
    /// The owner changed, and nobody has read since.
    changed: bool,
    /// An answer to an abandoned conversion came after all.
    late: bool,
}

impl Reader {
    pub fn open() -> Result<Reader> {
        let (conn, screen) = RustConnection::connect(None)?;
        let root = conn.setup().roots[screen].root;
        let atoms = Atoms::new(&conn)?.reply()?;
        let window = conn.generate_id()?;
        let aux = CreateWindowAux::new().event_mask(EventMask::PROPERTY_CHANGE);
        conn.create_window(0, window, root, 0, 0, 1, 1, 0, WindowClass::INPUT_ONLY, x11rb::COPY_FROM_PARENT, &aux)?;
        conn.flush()?;
        Ok(Reader { conn, window, atoms, turn: 0, changed: false, late: false })
    }

    /// From now on `take_changed` says when the clipboard got a new owner.
    pub fn watch(&self) -> Result<()> {
        self.conn.xfixes_query_version(5, 0)?.reply()?;
        self.conn.xfixes_select_selection_input(self.window, self.atoms.CLIPBOARD, SelectionEventMask::SET_SELECTION_OWNER)?;
        self.conn.flush()?;
        Ok(())
    }

    pub fn take_changed(&mut self) -> bool {
        std::mem::take(&mut self.changed)
    }

    pub fn take_late(&mut self) -> bool {
        std::mem::take(&mut self.late)
    }

    /// The window that owns the clipboard; 0 when nobody does.
    pub fn owner(&self) -> Window {
        self.conn.get_selection_owner(self.atoms.CLIPBOARD).ok().and_then(|c| c.reply().ok()).map_or(0, |r| r.owner)
    }

    /// Handles what has arrived, then waits for more until `deadline` or until `wake` is readable.
    /// False on the deadline.
    pub fn wait(&mut self, deadline: Instant, wake: Option<BorrowedFd>) -> Result<bool> {
        let mut any = false;
        while let Some(ev) = self.conn.poll_for_event()? {
            self.note(&ev);
            any = true;
        }
        Ok(any || self.sleep(deadline, wake)?)
    }

    fn note(&mut self, ev: &Event) {
        match ev {
            Event::XfixesSelectionNotify(e) if e.selection == self.atoms.CLIPBOARD => self.changed = true,
            Event::SelectionNotify(_) => self.late = true,
            _ => {}
        }
    }

    fn sleep(&self, deadline: Instant, wake: Option<BorrowedFd>) -> Result<bool> {
        let left = deadline.saturating_duration_since(Instant::now());
        let left = Timespec { tv_sec: left.as_secs() as i64, tv_nsec: left.subsec_nanos().into() };
        let mut fds = vec![PollFd::from_borrowed_fd(self.conn.stream().as_fd(), PollFlags::IN)];
        fds.extend(wake.map(|w| PollFd::from_borrowed_fd(w, PollFlags::IN)));
        match poll(&mut fds, Some(&left)) {
            Ok(n) => Ok(n > 0),
            Err(rustix::io::Errno::INTR) => Ok(true),
            Err(e) => Err(e.into()),
        }
    }

    /// The next event that `wanted` takes; a new owner ends the wait.
    fn event<T>(&mut self, deadline: Instant, wanted: impl Fn(&Event) -> Option<T>) -> Result<T, Miss> {
        loop {
            while let Some(ev) = self.conn.poll_for_event()? {
                if let Some(t) = wanted(&ev) {
                    return Ok(t);
                }
                self.note(&ev);
                if self.changed {
                    return Err(Miss::Superseded);
                }
            }
            if !self.sleep(deadline, None)? {
                return Err(Miss::TimedOut);
            }
        }
    }

    /// What the owner gives for `target`.
    pub fn convert(&mut self, target: Atom, timeout: Duration) -> Result<Vec<u8>, Miss> {
        let deadline = Instant::now() + timeout;
        let a = &self.atoms;
        let property = [a.CLIPPY_READ_0, a.CLIPPY_READ_1, a.CLIPPY_READ_2, a.CLIPPY_READ_3][self.turn % 4];
        self.turn += 1;
        let (clipboard, incr) = (a.CLIPBOARD, a.INCR);
        let time = super::x11::x().ok_or_else(|| anyhow!("no X server"))?.server_time()?;
        self.conn.delete_property(self.window, property)?;
        self.conn.convert_selection(self.window, clipboard, target, property, time)?;
        self.conn.flush()?;
        let answer = self.event(deadline, |ev| match ev {
            Event::SelectionNotify(e) if e.time == time && e.target == target => Some(e.property),
            _ => None,
        })?;
        if answer == x11rb::NONE {
            return Err(Miss::Refused);
        }
        let (kind, first) = self.take(property)?;
        if kind != incr {
            return Ok(first);
        }
        // Deleting the property asked for the first piece; an empty one ends it.
        let mut out = Vec::new();
        loop {
            self.event(deadline, |ev| match ev {
                Event::PropertyNotify(e) if e.atom == property && e.state == Property::NEW_VALUE => Some(()),
                _ => None,
            })?;
            let (_, piece) = self.take(property)?;
            if piece.is_empty() {
                return Ok(out);
            }
            out.extend_from_slice(&piece);
        }
    }

    /// A property's type and bytes; it's deleted.
    fn take(&self, property: Atom) -> Result<(Atom, Vec<u8>)> {
        let r = self.conn.get_property(true, self.window, property, AtomEnum::ANY, 0, u32::MAX / 4)?.reply()?;
        self.conn.flush()?;
        Ok((r.type_, r.value))
    }

    pub fn targets(&mut self, timeout: Duration) -> Result<Vec<Atom>, Miss> {
        let bytes = self.convert(self.atoms.TARGETS, timeout)?;
        Ok(bytes.chunks_exact(4).map(|c| u32::from_ne_bytes(c.try_into().unwrap())).collect())
    }

    /// The text, as GTK reads it: UTF-8 first, Latin-1 last. `targets` empty: the owner didn't say.
    pub fn text(&mut self, targets: &[Atom], timeout: Duration) -> Result<Option<String>, Miss> {
        let a = &self.atoms;
        let string = Atom::from(AtomEnum::STRING);
        for target in [a.PLAIN_UTF8, a.UTF8_STRING, string] {
            if !targets.is_empty() && !targets.contains(&target) {
                continue;
            }
            let bytes = match self.convert(target, timeout) {
                Ok(b) => b,
                Err(Miss::Refused) => continue,
                Err(e) => return Err(e),
            };
            if let Some(text) = text_from(bytes, target == string, target == self.atoms.PLAIN_UTF8) {
                return Ok(Some(text));
            }
        }
        Ok(None)
    }

    /// An image's own bytes: PNG when it's offered, else the first kind we read.
    pub fn image(&mut self, targets: &[Atom]) -> Result<Option<Vec<u8>>, Miss> {
        let a = &self.atoms;
        let known = [a.PNG, a.JPEG, a.WEBP, a.GIF, a.BMP];
        let Some(target) = targets.iter().find(|t| **t == a.PNG).or_else(|| targets.iter().find(|t| known.contains(t))) else {
            return Ok(None);
        };
        match self.convert(*target, IMAGE_TIMEOUT) {
            Ok(b) => Ok(Some(b).filter(|b| !b.is_empty())),
            Err(Miss::Refused) => Ok(None),
            Err(e) => Err(e),
        }
    }
}

fn text_from(mut bytes: Vec<u8>, latin1: bool, crlf: bool) -> Option<String> {
    if let Some(end) = bytes.iter().position(|b| *b == 0) {
        bytes.truncate(end);
    }
    if latin1 {
        return Some(bytes.into_iter().map(char::from).collect());
    }
    let text = String::from_utf8(bytes).ok()?;
    Some(if crlf && text.contains('\r') { text.replace("\r\n", "\n").replace('\r', "\n") } else { text })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn text_is_read_as_gtk_reads_it() {
        assert_eq!(text_from(b"h\xc3\xa9\r\nb\0junk".to_vec(), false, true).as_deref(), Some("hé\nb"));
        assert_eq!(text_from(b"a\r\nb".to_vec(), false, false).as_deref(), Some("a\r\nb"));
        assert_eq!(text_from(b"caf\xe9".to_vec(), true, false).as_deref(), Some("café"));
        assert_eq!(text_from(b"caf\xe9".to_vec(), false, false), None);
    }
}
