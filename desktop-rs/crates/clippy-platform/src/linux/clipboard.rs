//! The clipboard, over XWayland (GNOME keeps X11's and Wayland's the same). Port of 0.5's
//! `capture/watcher.dart` and `clipboard_channel.cc`.
//!
//! Text is read on every change and by a text-only poll. Images are read only on a change or when
//! the extension says so (`clipboard_changed`), never on a timer. Nothing Clippy wrote is read.

use std::io::{Read as _, Write as _};
use std::os::fd::AsFd as _;
use std::os::unix::net::UnixStream;
use std::path::PathBuf;
use std::sync::Mutex;
use std::sync::mpsc::{Receiver, Sender, channel};
use std::thread;
use std::time::{Duration, Instant};

use anyhow::Result;

use super::owner::{self, Payload};
use super::selection::{CALL_TIMEOUT, Miss, Reader};
use crate::{ChangeFilter, ClipboardEvent, Snapshot, WatchControl};

enum Ask {
    /// The shell saw a new owner: read now, images included.
    Changed,
    /// Incognito: nothing is read; what's there on resuming was copied meanwhile.
    Paused(bool),
    Poll(Duration),
    Stop,
}

/// The running watcher's ear.
static WATCHER: Mutex<Option<(Sender<Ask>, UnixStream)>> = Mutex::new(None);

fn ask(a: Ask) {
    if let Some((tx, wake)) = WATCHER.lock().unwrap().as_mut() {
        let _ = tx.send(a);
        let _ = wake.write_all(&[1]);
    }
}

/// The extension's ClipboardChanged.
pub fn clipboard_changed() {
    ask(Ask::Changed);
}

pub fn pause_capture(on: bool) {
    ask(Ask::Paused(on));
}

/// How often the text is polled (Settings' `polling_ms`).
pub fn poll_text_every(ms: i64) {
    ask(Ask::Poll(Duration::from_millis(ms.clamp(100, 10_000) as u64)));
}

/// Keeps the watcher's thread alive; dropping it stops watching.
pub struct ClipboardWatcher {
    thread: Option<thread::JoinHandle<()>>,
}

impl Drop for ClipboardWatcher {
    fn drop(&mut self) {
        ask(Ask::Stop);
        if let Some(t) = self.thread.take() {
            let _ = t.join();
        }
    }
}

/// Starts watching on its own thread. `on_event` runs on that thread for each change.
pub fn start_clipboard_watcher(control: WatchControl, on_event: impl Fn(ClipboardEvent) + Send + 'static) -> Result<ClipboardWatcher> {
    let reader = Reader::open()?;
    reader.watch()?;
    let (tx, rx) = channel();
    let (ours, theirs) = UnixStream::pair()?;
    ours.set_nonblocking(true)?;
    theirs.set_nonblocking(true)?;
    *WATCHER.lock().unwrap() = Some((tx, theirs));
    let thread = thread::Builder::new().name("clipboard-watcher".into()).spawn(move || {
        let mut w = Watcher { reader, control, filter: ChangeFilter::default(), poll: Duration::from_millis(300), hung: false, paused: false, skip_next: false };
        if let Err(e) = w.run(&rx, ours, &on_event) {
            eprintln!("clippy: the clipboard watcher stopped: {e:#}");
        }
    })?;
    Ok(ClipboardWatcher { thread: Some(thread) })
}

struct Watcher {
    reader: Reader,
    control: WatchControl,
    filter: ChangeFilter,
    poll: Duration,
    /// The owner didn't answer: polls wait until it does, or until there's a new one.
    hung: bool,
    paused: bool,
    /// Resumed, but what was there couldn't be read: the next text is taken as that.
    skip_next: bool,
}

impl Watcher {
    fn run(&mut self, asks: &Receiver<Ask>, mut wake: UnixStream, on_event: &dyn Fn(ClipboardEvent)) -> Result<()> {
        // What's on the clipboard at launch, image included.
        self.read(true, on_event);
        let mut next_poll = Instant::now() + self.poll;
        loop {
            // A read given up for a newer copy has left it noted already.
            let mut changed = self.reader.take_changed();
            if !changed {
                self.reader.wait(next_poll, Some(wake.as_fd()))?;
                changed = self.reader.take_changed();
            }
            let mut buf = [0; 64];
            while matches!(wake.read(&mut buf), Ok(n) if n > 0) {}
            for a in asks.try_iter() {
                match a {
                    Ask::Stop => return Ok(()),
                    Ask::Changed => changed = true,
                    Ask::Poll(every) => self.poll = every,
                    Ask::Paused(on) => {
                        if self.paused && !on {
                            self.skip_current();
                            changed = false;
                        }
                        self.paused = on;
                    }
                }
            }
            if self.reader.take_late() {
                self.hung = false;
            }
            if changed {
                self.read(true, on_event);
                next_poll = Instant::now() + self.poll;
            } else if Instant::now() >= next_poll {
                if !self.hung {
                    self.read(false, on_event);
                }
                next_poll = Instant::now() + self.poll;
            }
        }
    }

    fn read(&mut self, with_image: bool, on_event: &dyn Fn(ClipboardEvent)) {
        if self.paused {
            return;
        }
        match self.snapshot(with_image) {
            Ok(snap) => {
                if with_image {
                    self.hung = false;
                }
                for ev in self.filter.events(snap, &self.control) {
                    if matches!(ev, ClipboardEvent::Text { .. }) && std::mem::take(&mut self.skip_next) {
                        continue;
                    }
                    // Read by tool/it/paste.sh: Clippy's own write is never captured.
                    super::log(&format!("[capture] emitted {}", if matches!(ev, ClipboardEvent::Image { .. }) { "image" } else { "text" }));
                    on_event(ev);
                }
            }
            Err(Miss::TimedOut) => {
                self.hung = true;
                super::log("[capture] clipboard read timed out");
            }
            Err(Miss::Broken(e)) => eprintln!("clippy: reading the clipboard: {e:#}"),
            Err(Miss::Refused | Miss::Superseded) => {}
        }
    }

    fn ours(&self) -> bool {
        let owner = self.reader.owner();
        owner == 0 || Some(owner) == owner::window()
    }

    fn snapshot(&mut self, with_image: bool) -> Result<Snapshot, Miss> {
        if self.ours() {
            return Ok(Snapshot::default());
        }
        let targets = match self.reader.targets(CALL_TIMEOUT) {
            Ok(t) => t,
            Err(Miss::Refused) => Vec::new(),
            Err(e) => return Err(e),
        };
        let hint = self.reader.atoms.SENSITIVE;
        let text = self.reader.text(&targets, CALL_TIMEOUT)?;
        // A password manager's copy may have landed between the two: look again before keeping
        // anything.
        let sensitive = targets.contains(&hint)
            || (text.is_some() && self.control.skip_sensitive() && self.reader.targets(CALL_TIMEOUT).is_ok_and(|t| t.contains(&hint)));
        if sensitive && self.control.skip_sensitive() {
            return Ok(Snapshot { text, sensitive, ..Default::default() });
        }
        let png = if with_image && !self.ours() { self.reader.image(&targets)?.and_then(|b| to_png(&b)) } else { None };
        Ok(Snapshot { text, png, sensitive })
    }

    /// Capture resumed: what's on the clipboard was copied while paused, so it's marked as seen.
    fn skip_current(&mut self) {
        match self.snapshot(true) {
            Ok(snap) => drop(self.filter.events(snap, &self.control)),
            Err(_) => self.skip_next = true,
        }
    }
}

/// The clipboard's text, if it holds any. A slow app gets a second.
pub fn read_text() -> Option<String> {
    static READER: Mutex<Option<Reader>> = Mutex::new(None);
    let mut held = READER.lock().unwrap();
    if held.is_none() {
        *held = Reader::open().ok();
    }
    let reader = held.as_mut()?;
    if Some(reader.owner()) == owner::window() {
        return owner::own_text();
    }
    let wait = Duration::from_secs(1);
    let targets = reader.targets(wait).ok()?;
    reader.text(&targets, wait).ok().flatten()
}

/// Replaces the clipboard with `text`.
pub fn write_text(text: &str) -> Result<()> {
    owner::write(Payload::Text(text.into()))
}

/// Replaces the clipboard with an image (PNG bytes, see [`to_png`]).
pub fn write_image(png: &[u8]) -> Result<()> {
    owner::write(Payload::Png(png.to_vec()))
}

/// Replaces the clipboard with files, as Files' Copy does: paste puts them where it lands.
pub fn write_files(paths: &[PathBuf]) -> Result<()> {
    owner::write(Payload::Files(paths.to_vec()))
}

/// An image's bytes as PNG: the clipboard offers only PNG, and phones send JPEG.
pub fn to_png(bytes: &[u8]) -> Option<Vec<u8>> {
    if bytes.starts_with(b"\x89PNG\r\n\x1a\n") {
        return Some(bytes.to_vec());
    }
    let img = image::load_from_memory(bytes).ok()?;
    let mut out = Vec::new();
    img.write_to(&mut std::io::Cursor::new(&mut out), image::ImageFormat::Png).ok()?;
    Some(out)
}
