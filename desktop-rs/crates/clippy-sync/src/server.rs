//! The phones' WebSocket server on 0.0.0.0:43117, closed to strangers. Port of 0.5's
//! `sync/server.dart` and `guarded_socket.dart`: a connection must send its request head within
//! 8 KiB and open its first frame with a known key within 64 KiB, all within 10 s of connecting;
//! at most 4 may wait from one host and 32 in all. One thread per connection; the sync logic
//! hears about sessions over a channel and answers through each session's queue.

use std::collections::HashMap;
use std::io::{ErrorKind, Read, Write};
use std::net::{IpAddr, Shutdown, SocketAddr, TcpListener, TcpStream};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::mpsc::{Receiver, Sender, TryRecvError, channel};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

use base64::Engine;
use base64::engine::general_purpose::STANDARD as B64;
use sha1::{Digest, Sha1};
use tungstenite::protocol::{CloseFrame, Role, WebSocketConfig, frame::coding::CloseCode};
use tungstenite::{Message, WebSocket};

use crate::wire::{Envelope, open_frame, seal_frame};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum KeySource {
    Pending,
    Paired,
}

/// A key a first frame may be sealed with: the waiting code's, then each phone's.
#[derive(Clone, Debug)]
pub struct Candidate {
    pub psk: [u8; 32],
    pub source: KeySource,
    pub device_id: Option<String>,
}

pub type SessionId = u64;

/// What the server tells the sync logic.
#[derive(Debug)]
pub enum Event {
    /// A connection's first frame opened with this key.
    Keyed { session: SessionId, peer: IpAddr, source: KeySource, key_device_id: Option<String>, queue: Sender<Outgoing> },
    Envelope { session: SessionId, envelope: Envelope },
    /// Gone. `peer_closed`: the phone closed with a close frame (it backgrounds this way), not a
    /// ping timeout or a dead socket.
    Closed { session: SessionId, peer_closed: bool },
}

#[derive(Debug)]
pub enum Outgoing {
    Send(Envelope),
    Close(u16),
}

pub struct Limits {
    pub head: usize,
    pub pre_key: usize,
    pub key_within: Duration,
    pub ping: Duration,
    pub per_host: usize,
    pub total: usize,
}

impl Default for Limits {
    fn default() -> Self {
        Limits { head: 8192, pre_key: 65536, key_within: Duration::from_secs(10), ping: Duration::from_secs(10), per_host: 4, total: 32 }
    }
}

pub struct Server {
    pub port: u16,
    stop: Arc<AtomicBool>,
}

impl Drop for Server {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::SeqCst);
    }
}

impl Server {
    /// Binds 0.0.0.0 (or `address`); a taken port is an error.
    pub fn start(address: IpAddr, port: u16, candidates: Arc<Mutex<Vec<Candidate>>>, events: Sender<Event>, limits: Limits) -> std::io::Result<Server> {
        let listener = TcpListener::bind(SocketAddr::new(address, port))?;
        let port = listener.local_addr()?.port();
        listener.set_nonblocking(true)?;
        let stop = Arc::new(AtomicBool::new(false));
        let limits = Arc::new(limits);
        let next = Arc::new(AtomicU64::new(1));
        let waiting: Arc<Mutex<HashMap<IpAddr, usize>>> = Arc::default();
        let s = stop.clone();
        thread::Builder::new().name("sync-accept".into()).spawn(move || {
            while !s.load(Ordering::SeqCst) {
                match listener.accept() {
                    Ok((stream, peer)) => {
                        let host = peer.ip();
                        let slot = {
                            let mut w = waiting.lock().unwrap();
                            let all: usize = w.values().sum();
                            if w.get(&host).copied().unwrap_or(0) >= limits.per_host || all >= limits.total {
                                None
                            } else {
                                *w.entry(host).or_default() += 1;
                                Some(Slot { host, waiting: waiting.clone(), held: true })
                            }
                        };
                        let Some(slot) = slot else {
                            let mut stream = stream;
                            let _ = stream.write_all(&plain(503));
                            let _ = stream.shutdown(Shutdown::Both);
                            continue;
                        };
                        let ctx = Conn {
                            id: next.fetch_add(1, Ordering::SeqCst),
                            candidates: candidates.clone(),
                            events: events.clone(),
                            limits: limits.clone(),
                            stop: s.clone(),
                        };
                        let _ = thread::Builder::new().name("sync-session".into()).spawn(move || ctx.run(stream, peer, slot));
                    }
                    Err(e) if e.kind() == ErrorKind::WouldBlock => thread::sleep(Duration::from_millis(50)),
                    Err(_) => thread::sleep(Duration::from_millis(50)),
                }
            }
        })?;
        Ok(Server { port, stop })
    }
}

/// A connection's place among the waiting ones, until it's keyed or gone.
struct Slot {
    host: IpAddr,
    waiting: Arc<Mutex<HashMap<IpAddr, usize>>>,
    held: bool,
}

impl Slot {
    fn release(&mut self) {
        if !self.held {
            return;
        }
        self.held = false;
        let mut w = self.waiting.lock().unwrap();
        if let Some(n) = w.get_mut(&self.host) {
            *n -= 1;
            if *n == 0 {
                w.remove(&self.host);
            }
        }
    }
}

impl Drop for Slot {
    fn drop(&mut self) {
        self.release();
    }
}

fn plain(status: u16) -> Vec<u8> {
    let reason = match status {
        400 => "Bad Request",
        404 => "Not Found",
        _ => "Service Unavailable",
    };
    format!("HTTP/1.1 {status} {reason}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n").into_bytes()
}

/// What a request head asks for: 101 with the client's key for a WebSocket upgrade, 404 for any
/// other plain request, 400 for anything odd. Any path is taken, as v0.4.2's `ws` did.
pub fn parse_upgrade(head: &[u8]) -> (u16, Option<String>) {
    let text: String = head.iter().map(|&b| b as char).collect();
    let mut lines = text.split("\r\n");
    let request: Vec<&str> = lines.next().unwrap_or("").split(' ').collect();
    let mut headers: HashMap<String, Vec<String>> = HashMap::new();
    for line in lines {
        if line.is_empty() {
            continue;
        }
        let Some(colon) = line.find(':').filter(|&c| c > 0) else { return (400, None) };
        // No obsolete line folding, no names with spaces: odd, so refused.
        if line.starts_with(' ') || line.starts_with('\t') || line[..colon].contains(' ') {
            return (400, None);
        }
        headers.entry(line[..colon].to_lowercase()).or_default().push(line[colon + 1..].trim().to_string());
    }
    let tokens = |name: &str| -> Vec<String> {
        headers.get(name).into_iter().flatten().flat_map(|v| v.split(',').map(|t| t.trim().to_lowercase())).collect()
    };
    if request.len() != 3 || !request[2].starts_with("HTTP/1.") {
        return (400, None);
    }
    if !headers.contains_key("upgrade") {
        return (if request[0] == "GET" { 404 } else { 400 }, None);
    }
    let keys = headers.get("sec-websocket-key").cloned().unwrap_or_default();
    if request[0] != "GET"
        || !tokens("upgrade").iter().any(|t| t == "websocket")
        || !tokens("connection").iter().any(|t| t == "upgrade")
        || headers.get("sec-websocket-version").map(|v| v.join(",")) != Some("13".into())
        || keys.len() != 1
        || keys[0].is_empty()
    {
        return (400, None);
    }
    (101, Some(keys[0].clone()))
}

pub fn accept_key(key: &str) -> String {
    B64.encode(Sha1::digest(format!("{key}258EAFA5-E914-47DA-95CA-C5AB0DC85B11").as_bytes()))
}

struct Conn {
    id: SessionId,
    candidates: Arc<Mutex<Vec<Candidate>>>,
    events: Sender<Event>,
    limits: Arc<Limits>,
    stop: Arc<AtomicBool>,
}

impl Conn {
    /// Reads the request head through its blank line, at most `limit` bytes, before `deadline`.
    fn read_head(stream: &mut TcpStream, limit: usize, deadline: Instant) -> Option<(Vec<u8>, Vec<u8>)> {
        let mut buf = Vec::new();
        let mut chunk = [0u8; 1024];
        loop {
            if Instant::now() >= deadline {
                return None;
            }
            match stream.read(&mut chunk) {
                Ok(0) => return None,
                Ok(n) => {
                    buf.extend_from_slice(&chunk[..n]);
                    if let Some(end) = buf.windows(4).position(|w| w == b"\r\n\r\n").map(|p| p + 4) {
                        if end > limit {
                            return None;
                        }
                        let rest = buf.split_off(end);
                        return Some((buf, rest));
                    }
                    if buf.len() > limit {
                        return None;
                    }
                }
                Err(e) if matches!(e.kind(), ErrorKind::WouldBlock | ErrorKind::TimedOut) => continue,
                Err(_) => return None,
            }
        }
    }

    fn run(self, mut stream: TcpStream, peer: SocketAddr, mut slot: Slot) {
        let started = Instant::now();
        let deadline = started + self.limits.key_within;
        let _ = stream.set_nonblocking(false);
        let _ = stream.set_read_timeout(Some(Duration::from_millis(100)));
        let _ = stream.set_nodelay(true);
        let Some((head, rest)) = Self::read_head(&mut stream, self.limits.head, deadline) else {
            let _ = stream.shutdown(Shutdown::Both);
            return;
        };
        let (status, key) = parse_upgrade(&head);
        let Some(key) = key.filter(|_| status == 101) else {
            let _ = stream.write_all(&plain(status));
            let _ = stream.shutdown(Shutdown::Both);
            return;
        };
        // RFC 6455 §4.2.2 by hand; no extensions (no permessage-deflate), as v0.4.2's `ws`.
        let reply = format!(
            "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: {}\r\n\r\n",
            accept_key(&key)
        );
        if stream.write_all(reply.as_bytes()).is_err() {
            return;
        }
        // Before a key, anyone on the LAN: frames and messages are capped at the pre-key limit.
        let pre_key = WebSocketConfig::default().max_message_size(Some(self.limits.pre_key)).max_frame_size(Some(self.limits.pre_key));
        let mut ws = WebSocket::from_partially_read(stream, rest, Role::Server, Some(pre_key));
        let mut psk: Option<[u8; 32]> = None;
        let (tx, rx): (Sender<Outgoing>, Receiver<Outgoing>) = channel();
        let mut last_ping = Instant::now();
        let mut last_pong = Instant::now();
        let mut peer_closed = false;
        let mut keyed_reported = false;
        loop {
            if self.stop.load(Ordering::SeqCst) {
                let _ = ws.close(Some(CloseFrame { code: CloseCode::Away, reason: "".into() }));
                let _ = ws.flush();
                break;
            }
            if psk.is_none() && Instant::now() >= deadline {
                break;
            }
            // What the sync logic queued for this phone.
            let mut closing = false;
            loop {
                match rx.try_recv() {
                    Ok(Outgoing::Send(e)) => {
                        if let Some(k) = psk {
                            let _ = ws.write(Message::text(seal_frame(&k, e.encode().as_bytes())));
                        }
                    }
                    Ok(Outgoing::Close(code)) => {
                        let _ = ws.close(Some(CloseFrame { code: CloseCode::from(code), reason: "".into() }));
                        closing = true;
                        break;
                    }
                    Err(TryRecvError::Empty) | Err(TryRecvError::Disconnected) => break,
                }
            }
            let _ = ws.flush();
            if closing {
                // Let the close frame go, then drop.
                let until = Instant::now() + Duration::from_secs(1);
                while Instant::now() < until && ws.read().is_ok() {}
                break;
            }
            // Pings: a phone that stops answering is closed after two.
            if psk.is_some() && last_ping.elapsed() >= self.limits.ping {
                if last_pong.elapsed() > self.limits.ping * 2 + Duration::from_secs(1) {
                    break;
                }
                let _ = ws.send(Message::Ping(Vec::new().into()));
                last_ping = Instant::now();
            }
            match ws.read() {
                Ok(Message::Text(text)) => {
                    if let Some(k) = psk {
                        // A keyed session's bad frame is dropped, never re-keys.
                        if let Some(plain) = open_frame(&k, &text) {
                            self.deliver(&plain);
                        }
                        continue;
                    }
                    let cands = self.candidates.lock().unwrap().clone();
                    match cands.into_iter().find_map(|c| open_frame(&c.psk, &text).map(|p| (c, p))) {
                        Some((c, plain)) => {
                            psk = Some(c.psk);
                            slot.release();
                            // Keyed: the phone is known, so files' chunks may come.
                            ws.set_config(|cfg| {
                                *cfg = cfg.max_message_size(Some(4 << 20)).max_frame_size(Some(4 << 20));
                            });
                            if !keyed_reported {
                                keyed_reported = true;
                                let _ = self.events.send(Event::Keyed {
                                    session: self.id,
                                    peer: peer.ip(),
                                    source: c.source,
                                    key_device_id: c.device_id,
                                    queue: tx.clone(),
                                });
                            }
                            self.deliver(&plain);
                        }
                        None => {
                            // No key opens it: a forgotten phone or a stranger.
                            let _ = ws.close(Some(CloseFrame { code: CloseCode::Policy, reason: "".into() }));
                            let _ = ws.flush();
                            break;
                        }
                    }
                }
                Ok(Message::Pong(_)) => last_pong = Instant::now(),
                Ok(Message::Close(_)) => {
                    peer_closed = true;
                    let _ = ws.flush();
                    break;
                }
                // Binary frames are ignored, as v0.4.2; pings are answered by tungstenite.
                Ok(_) => {}
                Err(tungstenite::Error::Io(e)) if matches!(e.kind(), ErrorKind::WouldBlock | ErrorKind::TimedOut) => {}
                Err(_) => break,
            }
        }
        if keyed_reported {
            let _ = self.events.send(Event::Closed { session: self.id, peer_closed });
        }
        let _ = ws.get_mut().shutdown(Shutdown::Both);
    }

    fn deliver(&self, plain: &[u8]) {
        if let Ok(text) = std::str::from_utf8(plain)
            && let Some(envelope) = Envelope::decode(text)
        {
            let _ = self.events.send(Event::Envelope { session: self.id, envelope });
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn upgrade_heads() {
        let ok = b"GET /any HTTP/1.1\r\nHost: x\r\nUpgrade: websocket\r\nConnection: keep-alive, Upgrade\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n";
        assert_eq!(parse_upgrade(ok), (101, Some("dGhlIHNhbXBsZSBub25jZQ==".into())));
        assert_eq!(parse_upgrade(b"GET / HTTP/1.1\r\nHost: x\r\n\r\n").0, 404);
        assert_eq!(parse_upgrade(b"POST / HTTP/1.1\r\nHost: x\r\n\r\n").0, 400);
        assert_eq!(parse_upgrade(b"GET / HTTP/1.1\r\n folded\r\n\r\n").0, 400);
        // RFC 6455's example.
        assert_eq!(accept_key("dGhlIHNhbXBsZSBub25jZQ=="), "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=");
    }
}
