//! Tells phones on the network where this computer is: mDNS `_clippy._tcp`, port 43117, TXT
//! `device_id` and `version`. Phones ask only after two failed reconnects, to find a changed
//! address. Port of 0.5's `sync/advertiser.dart`, which publishes through Avahi; here the
//! `mdns-sd` responder does it, answering on each interface with that interface's address.

use std::collections::HashMap;

use mdns_sd::{ServiceDaemon, ServiceInfo};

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

    /// A phone browsing `_clippy._tcp` finds this computer with its port and TXT.
    #[test]
    fn a_browser_finds_it() {
        use mdns_sd::ServiceEvent;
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
