//! Tests: the parts of the Secret Service Clippy uses, in memory, on a bus of their own that starts
//! no services (never the person's keyring). Port of 0.5's `safe_storage_test.dart`.

use std::collections::HashMap;
use std::io::{BufRead as _, BufReader};
use std::process::{Child, Command, Stdio};
use std::sync::{Arc, Mutex};

use base64::Engine as _;
use clippy_core::codes::Cipher as _;
use zbus::blocking::Connection;
use zbus::blocking::connection::Builder;
use zbus::object_server::SignalEmitter;
use zbus::zvariant::{OwnedObjectPath, OwnedValue, Value};

use super::safe_storage::tests::{opened, with_password};

const V2: &str = "chrome_libsecret_os_crypt_password_v2";
const LOGIN: &str = "/org/freedesktop/secrets/collection/login";
const PROMPT: &str = "/org/freedesktop/secrets/prompt/p1";

fn path(p: &str) -> OwnedObjectPath {
    OwnedObjectPath::try_from(p).unwrap()
}

#[derive(Clone)]
struct Item {
    attrs: HashMap<String, String>,
    value: Vec<u8>,
    label: String,
}

struct Keyring {
    items: HashMap<String, Item>,
    locked: bool,
    /// False: Unlock needs the dialog.
    unlock_works: bool,
    /// KeePassXC's ways: a locked collection whose search answers nothing, and a CreateItem that
    /// always asks.
    collection_locked: bool,
    hide_when_locked: bool,
    create_asks: bool,
    /// What the dialog's person does; and a store that keeps another value.
    accepts: bool,
    corrupt: bool,
    prompts: usize,
    pending: Option<Pending>,
}

#[derive(Clone)]
enum Pending {
    Unlock(Vec<OwnedObjectPath>),
    Create(Item),
}

type Shared = Arc<Mutex<Keyring>>;

impl Keyring {
    fn store(&mut self, mut item: Item) -> String {
        if self.corrupt {
            item.value.push(1);
        }
        let p = format!("{LOGIN}/{}", self.items.len() + 1);
        self.items.insert(p.clone(), item);
        p
    }
}

struct Service(Shared);

#[zbus::interface(name = "org.freedesktop.Secret.Service")]
impl Service {
    fn open_session(&self, _algorithm: String, _input: Value<'_>) -> (OwnedValue, OwnedObjectPath) {
        (OwnedValue::try_from(Value::from("")).unwrap(), path("/org/freedesktop/secrets/session/s1"))
    }

    fn search_items(&self, want: HashMap<String, String>) -> (Vec<OwnedObjectPath>, Vec<OwnedObjectPath>) {
        let k = self.0.lock().unwrap();
        if k.collection_locked && k.hide_when_locked {
            return (vec![], vec![]);
        }
        let hits = k.items.iter().filter(|(_, i)| want.iter().all(|(a, v)| i.attrs.get(a) == Some(v))).map(|(p, _)| path(p)).collect();
        if k.locked { (vec![], hits) } else { (hits, vec![]) }
    }

    fn unlock(&self, paths: Vec<OwnedObjectPath>) -> (Vec<OwnedObjectPath>, OwnedObjectPath) {
        let mut k = self.0.lock().unwrap();
        if k.unlock_works {
            k.locked = false;
            k.collection_locked = false;
            return (paths, path("/"));
        }
        k.pending = Some(Pending::Unlock(paths));
        (vec![], path(PROMPT))
    }

    #[allow(clippy::type_complexity)]
    fn get_secrets(&self, items: Vec<OwnedObjectPath>, session: OwnedObjectPath) -> HashMap<OwnedObjectPath, (OwnedObjectPath, Vec<u8>, Vec<u8>, String)> {
        let k = self.0.lock().unwrap();
        let secret = |p: &OwnedObjectPath| (session.clone(), vec![], k.items[p.as_str()].value.clone(), "text/plain".to_string());
        items.iter().map(|p| (p.clone(), secret(p))).collect()
    }

    fn read_alias(&self, _name: String) -> OwnedObjectPath {
        path(LOGIN)
    }
}

struct Collection(Shared);

#[zbus::interface(name = "org.freedesktop.Secret.Collection")]
impl Collection {
    #[zbus(property)]
    fn locked(&self) -> bool {
        self.0.lock().unwrap().collection_locked
    }

    fn create_item(
        &self,
        properties: HashMap<String, OwnedValue>,
        secret: (OwnedObjectPath, Vec<u8>, Vec<u8>, String),
        _replace: bool,
    ) -> (OwnedObjectPath, OwnedObjectPath) {
        let label = String::try_from(properties["org.freedesktop.Secret.Item.Label"].try_clone().unwrap()).unwrap();
        let attrs = HashMap::try_from(properties["org.freedesktop.Secret.Item.Attributes"].try_clone().unwrap()).unwrap();
        let item = Item { attrs, value: secret.2, label };
        let mut k = self.0.lock().unwrap();
        if k.create_asks {
            k.pending = Some(Pending::Create(item));
            return (path("/"), path(PROMPT));
        }
        (path(&k.store(item)), path("/"))
    }
}

struct Prompt(Shared);

#[zbus::interface(name = "org.freedesktop.Secret.Prompt")]
impl Prompt {
    async fn prompt(&self, _window: String, #[zbus(signal_emitter)] emitter: SignalEmitter<'_>) {
        let (dismissed, result) = {
            let mut k = self.0.lock().unwrap();
            k.prompts += 1;
            match k.pending.take().filter(|_| k.accepts) {
                None => (true, Value::from("")),
                Some(Pending::Unlock(paths)) => {
                    k.locked = false;
                    k.collection_locked = false;
                    (false, Value::from(paths))
                }
                Some(Pending::Create(item)) => (false, Value::from(path(&k.store(item)))),
            }
        };
        let _ = emitter.completed(dismissed, result).await;
    }

    #[zbus(signal)]
    async fn completed(emitter: &SignalEmitter<'_>, dismissed: bool, result: Value<'_>) -> zbus::Result<()>;
}

struct Bus {
    daemon: Child,
    config: std::path::PathBuf,
    _service: Option<Connection>,
    app: Connection,
    keyring: Shared,
}

impl Drop for Bus {
    fn drop(&mut self) {
        let _ = self.daemon.kill();
        let _ = self.daemon.wait();
        let _ = std::fs::remove_file(&self.config);
    }
}

/// A bus with the fake on it (`service`), or with nothing.
fn bus(service: bool) -> Bus {
    static N: std::sync::atomic::AtomicU32 = std::sync::atomic::AtomicU32::new(0);
    let n = N.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
    let config = std::env::temp_dir().join(format!("clippy-bus-{}-{n}.conf", std::process::id()));
    std::fs::write(
        &config,
        r#"<busconfig><type>session</type><listen>unix:tmpdir=/tmp</listen><auth>EXTERNAL</auth>
<policy context="default"><allow send_destination="*" eavesdrop="true"/><allow eavesdrop="true"/><allow own="*"/></policy></busconfig>"#,
    )
    .unwrap();
    let mut daemon = Command::new("dbus-daemon")
        .arg(format!("--config-file={}", config.display()))
        .args(["--nofork", "--print-address=1"])
        .stdout(Stdio::piped())
        .spawn()
        .expect("dbus-daemon");
    let mut address = String::new();
    BufReader::new(daemon.stdout.take().unwrap()).read_line(&mut address).unwrap();
    let address = address.trim();
    let keyring = Arc::new(Mutex::new(Keyring {
        items: HashMap::new(),
        locked: false,
        unlock_works: true,
        collection_locked: false,
        hide_when_locked: false,
        create_asks: false,
        accepts: true,
        corrupt: false,
        prompts: 0,
        pending: None,
    }));
    let serve = || {
        let b = Builder::address(address)?.name("org.freedesktop.secrets")?;
        let b = b.serve_at("/org/freedesktop/secrets", Service(keyring.clone()))?;
        b.serve_at(LOGIN, Collection(keyring.clone()))?.serve_at(PROMPT, Prompt(keyring.clone()))?.build()
    };
    let service = service.then(|| serve().unwrap());
    let app = Builder::address(address).unwrap().build().unwrap();
    Bus { daemon, config, _service: service, app, keyring }
}

impl Bus {
    /// v0.4.2's item.
    fn with_item(self) -> Bus {
        let attrs = [("xdg:schema", V2), ("application", "clippy")].map(|(k, v)| (k.to_string(), v.to_string()));
        let item = Item { attrs: attrs.into(), value: b"testpassword".to_vec(), label: "clippy Safe Storage".into() };
        self.keyring.lock().unwrap().items.insert(format!("{LOGIN}/9"), item);
        self
    }

    fn set(&self, f: impl FnOnce(&mut Keyring)) {
        f(&mut self.keyring.lock().unwrap());
    }

    /// (items, dialogs shown).
    fn seen(&self) -> (usize, usize) {
        let k = self.keyring.lock().unwrap();
        (k.items.len(), k.prompts)
    }
}

#[test]
fn v042s_item_is_found_and_none_is_made() {
    let b = bus(true).with_item();
    let s = opened(&b.app, "clippy", false);
    assert!(s.available());
    assert_eq!(with_password("testpassword").decrypt(&s.encrypt("JBSWY3DPEHPK3PXP").unwrap()).unwrap(), "JBSWY3DPEHPK3PXP");
    assert_eq!(b.seen(), (1, 0));
}

#[test]
fn without_one_it_is_made_as_v042_would_and_found_next_time() {
    let b = bus(true);
    let s = opened(&b.app, "clippy", false);
    assert!(s.available());
    let item = b.keyring.lock().unwrap().items.values().next().unwrap().clone();
    assert_eq!(item.label, "clippy Safe Storage");
    assert_eq!((item.attrs["xdg:schema"].as_str(), item.attrs["application"].as_str(), item.attrs.len()), (V2, "clippy", 2));
    assert_eq!(base64::engine::general_purpose::STANDARD.decode(&item.value).unwrap().len(), 16);
    assert_eq!(opened(&b.app, "clippy", false).decrypt(&s.encrypt("A").unwrap()).unwrap(), "A");
    assert_eq!(b.seen().0, 1);
}

#[test]
fn a_locked_item_is_unlocked_or_left_for_opening_codes() {
    let b = bus(true).with_item();
    b.set(|k| k.locked = true);
    assert!(opened(&b.app, "clippy", false).available(), "unlocked without a dialog");

    let b = bus(true).with_item();
    b.set(|k| (k.locked, k.unlock_works) = (true, false));
    let s = opened(&b.app, "clippy", false);
    assert!(!s.available() && s.locked());
    assert_eq!(b.seen(), (1, 0), "no second key, no dialog at start");
    let s = opened(&b.app, "clippy", true);
    assert!(s.available());
    assert_eq!(b.seen(), (1, 1));
}

#[test]
fn a_service_that_asks_before_storing() {
    let b = bus(true);
    b.set(|k| (k.create_asks, k.accepts) = (true, false));
    assert!(opened(&b.app, "clippy", false).locked());
    assert_eq!(b.seen(), (0, 0));
    assert!(opened(&b.app, "clippy", true).locked(), "dismissed");
    assert_eq!(b.seen(), (0, 1));
    b.set(|k| k.accepts = true);
    let s = opened(&b.app, "clippy", true);
    assert!(s.available());
    assert_eq!(b.seen(), (1, 2));
    assert_eq!(opened(&b.app, "clippy", false).decrypt(&s.encrypt("A").unwrap()).unwrap(), "A", "really stored");
}

#[test]
fn a_locked_collection_that_hides_the_item_never_gets_a_second_key() {
    let b = bus(true).with_item();
    b.set(|k| (k.collection_locked, k.hide_when_locked, k.unlock_works) = (true, true, false));
    assert!(opened(&b.app, "clippy", false).locked());
    assert_eq!(b.seen(), (1, 0));
    let s = opened(&b.app, "clippy", true);
    assert_eq!(s.decrypt(&with_password("testpassword").encrypt("A").unwrap()).unwrap(), "A");
    assert_eq!(b.seen(), (1, 1));
}

#[test]
fn a_key_the_keyring_changed_or_no_keyring_at_all() {
    let b = bus(true);
    b.set(|k| k.corrupt = true);
    let s = opened(&b.app, "clippy", false);
    assert!(!s.available() && !s.locked());
    let s = opened(&bus(false).app, "clippy", false);
    assert!(!s.available() && !s.locked());
}

#[test]
fn other_channels_have_their_own_key() {
    let b = bus(true).with_item();
    let dev = opened(&b.app, "clippy-dev", false);
    assert!(dev.available());
    assert_eq!(b.seen().0, 2);
    assert!(with_password("testpassword").decrypt(&dev.encrypt("A").unwrap()).is_err());
}
