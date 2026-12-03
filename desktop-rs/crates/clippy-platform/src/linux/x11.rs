//! Our own connection to XWayland, beside GPUI's: window ids are the server's, so a window GPUI
//! made is placed, shown and hidden from here.

use std::sync::{Mutex, OnceLock};

use x11rb::connection::Connection;
use x11rb::protocol::xproto::{Atom, ConnectionExt as _, CreateWindowAux, EventMask, PropMode, Window, WindowClass};
use x11rb::protocol::Event;
use x11rb::rust_connection::RustConnection;
use x11rb::wrapper::ConnectionExt as _;

x11rb::atom_manager! {
    pub Atoms: AtomsCookie {
        UTF8_STRING,
        WM_NAME,
        _NET_WM_NAME,
        _NET_WM_USER_TIME,
        _NET_WM_WINDOW_TYPE,
        _NET_WM_WINDOW_TYPE_NORMAL,
        _NET_ACTIVE_WINDOW,
        _MOTIF_WM_HINTS,
        CLIPPY_TIME,
    }
}

pub struct X {
    pub conn: RustConnection,
    pub root: Window,
    pub atoms: Atoms,
    /// Never mapped: `server_time` marks a property on it, one thread at a time.
    helper: Mutex<Window>,
}

impl X {
    fn open() -> anyhow::Result<X> {
        let (conn, screen) = RustConnection::connect(None)?;
        let root = conn.setup().roots[screen].root;
        let atoms = Atoms::new(&conn)?.reply()?;
        let helper = conn.generate_id()?;
        conn.create_window(0, helper, root, 0, 0, 1, 1, 0, WindowClass::INPUT_ONLY, x11rb::COPY_FROM_PARENT, &CreateWindowAux::new().event_mask(EventMask::PROPERTY_CHANGE))?;
        conn.flush()?;
        Ok(X { conn, root, atoms, helper: Mutex::new(helper) })
    }

    /// The X server's time now, newer than any input so far.
    pub fn server_time(&self) -> anyhow::Result<u32> {
        let helper = self.helper.lock().unwrap();
        self.conn.change_property32(PropMode::APPEND, *helper, self.atoms.CLIPPY_TIME, Atom::from(x11rb::protocol::xproto::AtomEnum::CARDINAL), &[])?;
        self.conn.flush()?;
        loop {
            if let Event::PropertyNotify(e) = self.conn.wait_for_event()?
                && e.window == *helper
            {
                return Ok(e.time);
            }
        }
    }
}

/// The connection, opened once. None without an X server (then there's no panel to place).
pub fn x() -> Option<&'static X> {
    static X11: OnceLock<Option<X>> = OnceLock::new();
    X11.get_or_init(|| X::open().inspect_err(|e| eprintln!("clippy: X11: {e:#}")).ok()).as_ref()
}
