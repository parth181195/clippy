//! Tells phones on the network where this computer is: mDNS `_clippy._tcp`, port 43117, TXT
//! `device_id` and `version`. Phones ask only after two failed reconnects, to find a changed
//! address. Port of 0.5's `sync/advertiser.dart`, which publishes through Avahi; so does this on
//! Linux. On Windows the `mdns-sd` responder does it, answering on each interface with that
//! interface's address.

#[cfg(target_os = "linux")]
pub use avahi::Advertiser;
#[cfg(not(target_os = "linux"))]
pub use responder::Advertiser;

#[cfg(not(target_os = "linux"))]
pub const SERVICE: &str = "_clippy._tcp.local.";

/// A DNS-SD instance name: at most 63 bytes of UTF-8, cut on a character.
pub fn mdns_name(name: &str) -> String {
    let mut out = String::new();
    for ch in name.chars() {
        if out.len() + ch.len_utf8() > 63 {
            break;
        }
        out.push(ch);
    }
    let cut = out.trim();
    if cut.is_empty() { "clippy-desktop".into() } else { cut.into() }
}

#[cfg(not(target_os = "linux"))]
mod responder {
    use std::collections::HashMap;

    use mdns_sd::{ServiceDaemon, ServiceInfo};

    use super::{SERVICE, mdns_name};

    #[derive(Default)]
    pub struct Advertiser {
        daemon: Option<ServiceDaemon>,
        fullname: Option<String>,
    }

    impl Advertiser {
        /// False when nothing could advertise: sync still works by the QR's address.
        pub fn start(&mut self, name: &str, device_id: &str, port: u16, version: &str) -> bool {
            self.stop();
            let Ok(daemon) = ServiceDaemon::new() else { return false };
            let host = format!("{}.local.", std::env::var("COMPUTERNAME").unwrap_or_else(|_| "clippy-desktop".into()).to_lowercase());
            let props: HashMap<String, String> = [("device_id".to_string(), device_id.to_string()), ("version".to_string(), version.to_string())].into();
            let Ok(info) = ServiceInfo::new(SERVICE, &mdns_name(name), &host, "", port, props).map(|i| i.enable_addr_auto()) else {
                let _ = daemon.shutdown();
                return false;
            };
            let fullname = info.get_fullname().to_string();
            if daemon.register(info).is_err() {
                let _ = daemon.shutdown();
                return false;
            }
            self.daemon = Some(daemon);
            self.fullname = Some(fullname);
            true
        }

        pub fn stop(&mut self) {
            if let (Some(d), Some(name)) = (self.daemon.take(), self.fullname.take()) {
                if let Ok(rx) = d.unregister(&name) {
                    // The goodbye goes out before the responder stops.
                    let _ = rx.recv_timeout(std::time::Duration::from_millis(500));
                }
                let _ = d.shutdown();
            }
        }

        pub fn active(&self) -> bool {
            self.daemon.is_some()
        }
    }

    impl Drop for Advertiser {
        fn drop(&mut self) {
            self.stop();
        }
    }
}

/// Avahi answers on each interface with that interface's address, handles name clashes and address
/// changes, and shares 5353 with nothing of ours.
#[cfg(target_os = "linux")]
mod avahi {
    use std::sync::atomic::{AtomicBool, Ordering};
    use std::sync::{Arc, Mutex};
    use std::time::Duration;

    use zbus::blocking::fdo::DBusProxy;
    use zbus::blocking::{Connection, MessageIterator, connection};
    use zbus::fdo::NameOwnerChanged;
    use zbus::message::Type;
    use zbus::zvariant::OwnedObjectPath;

    use super::mdns_name;

    const AVAHI: &str = "org.freedesktop.Avahi";
    const GROUP: &str = "org.freedesktop.Avahi.EntryGroup";
    const SERVER: &str = "org.freedesktop.Avahi.Server";
    /// The group's StateChanged: another host has the name.
    const COLLISION: i32 = 3;

    /// Its bus is there only from `start` to `stop`, on a thread of its own: Avahi may be slow to
    /// answer, or gone.
    #[derive(Default)]
    pub struct Advertiser {
        run: Option<Arc<Run>>,
    }

    #[derive(Default)]
    struct Run {
        active: AtomicBool,
        stopped: AtomicBool,
        conn: Mutex<Option<Connection>>,
    }

    /// As `clippy_platform::log`: a closed stdout is no reason to stop.
    fn log(line: std::fmt::Arguments) {
        use std::io::Write as _;
        let _ = writeln!(std::io::stdout(), "[clippy] [sync] {line}");
    }

    struct Service {
        name: String,
        device_id: String,
        port: u16,
        version: String,
    }

    impl Advertiser {
        /// Whether it's begun; `active` says once Avahi has it. Without Avahi, sync still works by
        /// the QR's address.
        pub fn start(&mut self, name: &str, device_id: &str, port: u16, version: &str) -> bool {
            self.stop();
            let run = Arc::new(Run::default());
            let service = Service { name: mdns_name(name), device_id: device_id.into(), port, version: version.into() };
            let worker = run.clone();
            let began = std::thread::Builder::new().name("avahi".into()).spawn(move || {
                if let Err(e) = publish(&worker, service)
                    && !worker.stopped.load(Ordering::Relaxed)
                {
                    log(format_args!("mdns unavailable: {e}"));
                }
                worker.active.store(false, Ordering::Relaxed);
            });
            self.run = began.is_ok().then_some(run);
            self.run.is_some()
        }

        pub fn stop(&mut self) {
            let Some(run) = self.run.take() else { return };
            run.stopped.store(true, Ordering::Relaxed);
            run.active.store(false, Ordering::Relaxed);
            // Avahi says goodbye for a client whose connection goes, and the thread's loop ends.
            if let Some(conn) = run.conn.lock().unwrap().take() {
                let _ = conn.close();
            }
        }

        pub fn active(&self) -> bool {
            self.run.as_ref().is_some_and(|r| r.active.load(Ordering::Relaxed))
        }
    }

    impl Drop for Advertiser {
        fn drop(&mut self) {
            self.stop();
        }
    }

    /// Until the connection closes: the service, again when Avahi restarts, under another name when
    /// another host has this one.
    fn publish(run: &Run, service: Service) -> zbus::Result<()> {
        let conn = connection::Builder::system()?.method_timeout(Duration::from_secs(2)).build()?;
        {
            let mut shared = run.conn.lock().unwrap();
            if run.stopped.load(Ordering::Relaxed) {
                return conn.close();
            }
            *shared = Some(conn.clone());
        }
        // Listened for before anything is asked.
        let messages = MessageIterator::from(&conn);
        let bus = DBusProxy::new(&conn)?;
        for rule in [
            format!("type='signal',sender='org.freedesktop.DBus',member='NameOwnerChanged',arg0='{AVAHI}'"),
            format!("type='signal',sender='{AVAHI}',interface='{GROUP}',member='StateChanged'"),
        ] {
            bus.add_match_rule(rule.as_str().try_into()?)?;
        }
        let mut name = service.name.clone();
        let mut group = add(run, &conn, &service, &name, None);
        for m in messages {
            let Ok(m) = m else { break };
            if m.message_type() != Type::Signal {
                continue;
            }
            if let Some(change) = NameOwnerChanged::from_message(m.clone()) {
                let Ok(args) = change.args() else { continue };
                if args.name() == AVAHI {
                    run.active.store(false, Ordering::Relaxed);
                    if args.new_owner().is_some() {
                        name.clone_from(&service.name);
                        group = add(run, &conn, &service, &name, None);
                    } else {
                        group = None;
                    }
                }
                continue;
            }
            let header = m.header();
            let of_ours = header.member().is_some_and(|x| x == "StateChanged")
                && group.as_ref().is_some_and(|g| header.path().is_some_and(|p| p.as_str() == g.as_str()));
            if of_ours && m.body().deserialize::<(i32, String)>().is_ok_and(|(state, _)| state == COLLISION) {
                let alternative = conn
                    .call_method(Some(AVAHI), "/", Some(SERVER), "GetAlternativeServiceName", &(&name,))
                    .and_then(|r| r.body().deserialize::<String>());
                let Ok(alternative) = alternative else { continue };
                name = mdns_name(&alternative);
                log(format_args!("mdns name taken: now \"{name}\""));
                group = add(run, &conn, &service, &name, group);
            }
        }
        Ok(())
    }

    /// A new group with the service in it; the old one goes first, or Avahi keeps it.
    fn add(run: &Run, conn: &Connection, s: &Service, name: &str, old: Option<OwnedObjectPath>) -> Option<OwnedObjectPath> {
        if let Some(old) = old {
            let _ = conn.call_method(Some(AVAHI), &old, Some(GROUP), "Free", &());
        }
        let added = || -> zbus::Result<OwnedObjectPath> {
            let group: OwnedObjectPath = conn.call_method(Some(AVAHI), "/", Some(SERVER), "EntryGroupNew", &())?.body().deserialize()?;
            let txt = [format!("device_id={}", s.device_id).into_bytes(), format!("version={}", s.version).into_bytes()];
            // Every interface, IPv4 and IPv6, no flags; Avahi's own domain and host.
            let service = (-1i32, -1i32, 0u32, name, "_clippy._tcp", "", "", s.port, &txt[..]);
            conn.call_method(Some(AVAHI), &group, Some(GROUP), "AddService", &service)?;
            conn.call_method(Some(AVAHI), &group, Some(GROUP), "Commit", &())?;
            Ok(group)
        };
        match added() {
            Ok(group) => {
                if !run.stopped.load(Ordering::Relaxed) {
                    run.active.store(true, Ordering::Relaxed);
                }
                log(format_args!("mdns: _clippy._tcp \"{name}\" on {}", s.port));
                Some(group)
            }
            Err(e) => {
                run.active.store(false, Ordering::Relaxed);
                log(format_args!("mdns unavailable: {e}"));
                None
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn names_fit_dns_sd() {
        assert_eq!(mdns_name("Pixel 8"), "Pixel 8");
        assert_eq!(mdns_name("   "), "clippy-desktop");
        let long = "é".repeat(40); // 80 bytes
        assert_eq!(mdns_name(&long).len(), 62);
    }

    /// A phone browsing `_clippy._tcp` finds this computer with its port and TXT. (On Linux it's
    /// Avahi's to say; desktop_flutter/tool/it/sync.sh checks what it's asked.)
    #[cfg(not(target_os = "linux"))]
    #[test]
    fn a_browser_finds_it() {
        use mdns_sd::{ServiceDaemon, ServiceEvent};
        let mut ad = Advertiser::default();
        assert!(ad.start("Clippy test", "clippy-desktop-test", 43999, "0.5.0-test"));
        let browser = ServiceDaemon::new().unwrap();
        let rx = browser.browse(SERVICE).unwrap();
        let until = std::time::Instant::now() + std::time::Duration::from_secs(8);
        let mut found = None;
        while found.is_none() && std::time::Instant::now() < until {
            if let Ok(ServiceEvent::ServiceResolved(info)) = rx.recv_timeout(std::time::Duration::from_millis(200))
                && info.get_fullname().starts_with("Clippy test.")
            {
                found = Some((info.get_port(), info.get_property_val_str("device_id").map(str::to_string)));
            }
        }
        let _ = browser.shutdown();
        ad.stop();
        assert_eq!(found, Some((43999, Some("clippy-desktop-test".into()))));
    }
}
