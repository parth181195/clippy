//! Two-factor secrets in Electron's safeStorage format on Linux, so v0.4.2, 0.5 and this app read
//! each other's codes: Chromium os_crypt `v11` blobs, AES-128-CBC with a key made from a password
//! the Secret Service holds. Port of 0.5's `codes/safe_storage.dart`.

use std::path::Path;
use std::sync::{Arc, Condvar, Mutex};
use std::time::{Duration, Instant};

use aes::cipher::block_padding::Pkcs7;
use aes::cipher::{BlockDecryptMut as _, BlockEncryptMut as _, KeyIvInit as _};
use anyhow::{Result, anyhow, bail};
use base64::Engine as _;
use base64::engine::general_purpose::STANDARD as B64;
use clippy_core::codes::Cipher;
use hmac::{Hmac, Mac as _};
use zbus::blocking::Connection;

use super::bus;
use super::secret_service::{Problem, SecretService};

const V2: &str = "chrome_libsecret_os_crypt_password_v2";
const V1: &str = "chrome_libsecret_os_crypt_password";
const IV: [u8; 16] = [0x20; 16];
/// A missing or stuck Secret Service can't hold the app up for longer.
const WAIT: Duration = Duration::from_secs(2);

type Key = [u8; 16];

/// PBKDF2-HMAC-SHA1 with Chromium's salt and one iteration: the first block is all there is.
fn derive(password: &[u8]) -> Key {
    let mut mac = Hmac::<sha1::Sha1>::new_from_slice(password).expect("any length");
    mac.update(b"saltysalt\0\0\0\x01");
    mac.finalize().into_bytes()[..16].try_into().expect("20 bytes")
}

#[derive(Clone, Copy, PartialEq)]
enum State {
    Opening,
    Open(Key),
    /// The keyring is locked, or wants the person's OK: the codes are fine, and opening Codes asks
    /// again.
    Locked,
    /// No keyring.
    Missing,
}

struct Shared {
    state: Mutex<State>,
    opened: Condvar,
    asked: Mutex<Option<Instant>>,
    application: String,
}

pub struct SafeStorage(Arc<Shared>);

impl SafeStorage {
    /// The key of the profile at `user_data`, made if there's none yet. Looked for on its own
    /// thread, without dialogs. Every profile but `clippy`'s has a key of its own.
    pub fn open(user_data: &Path) -> SafeStorage {
        let application = user_data.file_name().map_or("clippy".into(), |n| n.to_string_lossy().into_owned());
        let shared = Shared { state: Mutex::new(State::Opening), opened: Condvar::new(), asked: Mutex::new(None), application };
        let s = SafeStorage(Arc::new(shared));
        s.look(false);
        s
    }

    fn look(&self, prompt: bool) {
        let shared = self.0.clone();
        std::thread::spawn(move || {
            let found = match bus::session() {
                Some(conn) => open_key(conn, &shared.application, prompt),
                None => State::Missing,
            };
            *shared.state.lock().unwrap() = found;
            shared.opened.notify_all();
        });
    }

    fn state(&self) -> State {
        let held = self.0.state.lock().unwrap();
        *self.0.opened.wait_timeout_while(held, WAIT, |s| *s == State::Opening).unwrap().0
    }

    fn key(&self) -> Result<Key> {
        match self.state() {
            State::Open(k) => Ok(k),
            _ => Err(anyhow!(self.problem())),
        }
    }
}

/// Finds v0.4.2's key item, or creates one like it. Never a second key (that splits the codes): a
/// locked item, a locked default collection (KeePassXC hides items then) or a service that wants
/// the person's OK means locked, and nothing is created. With `prompt` (opening Codes) the keyring's
/// dialog runs instead. A created item is read back before it's used.
fn open_key(conn: &Connection, application: &str, prompt: bool) -> State {
    let locked = |why: &str| {
        super::log(&format!("[codes] keyring locked: {why}"));
        State::Locked
    };
    let open = || -> Result<State, Problem> {
        let secrets = SecretService::open(conn, prompt)?;
        let find = || -> Result<(Option<Key>, usize), Problem> {
            let mut still = 0;
            let mut names = vec![application];
            if application == "clippy" {
                names.push("Clippy");
            }
            for schema in [V2, V1] {
                for app in &names {
                    let (items, locked) = secrets.search(schema, app)?;
                    still += locked;
                    for item in items {
                        if let Some(p) = secrets.secret_of(&item)?.filter(|p| !p.is_empty()) {
                            return Ok((Some(derive(&p)), still));
                        }
                    }
                }
            }
            Ok((None, still))
        };
        let (found, still) = find()?;
        if let Some(k) = found {
            return Ok(State::Open(k));
        }
        if still > 0 {
            return Ok(locked("the item is locked"));
        }
        let Some(collection) = secrets.default_collection()? else { return Ok(State::Missing) };
        if secrets.is_locked(&collection)? {
            if !prompt {
                return Ok(locked("the default collection is locked"));
            }
            secrets.unlock(std::slice::from_ref(&collection))?;
            if secrets.is_locked(&collection)? {
                return Ok(locked("the unlock was dismissed"));
            }
            // Unlocked now: v0.4.2's item may have been hidden while locked.
            let (found, still) = find()?;
            if let Some(k) = found {
                return Ok(State::Open(k));
            }
            if still > 0 {
                return Ok(locked("the item is locked"));
            }
        }
        let mut random = [0u8; 16];
        if getrandom::fill(&mut random).is_err() {
            return Ok(State::Missing);
        }
        let password = B64.encode(random);
        let item = secrets.create(&collection, &format!("{application} Safe Storage"), V2, application, password.as_bytes())?;
        // Only a key that's really stored is used: one that isn't would lose every code added with
        // it at the next start.
        if secrets.secret_of(&item)?.as_deref() != Some(password.as_bytes()) {
            super::log("[codes] the keyring didn't keep the item");
            return Ok(State::Missing);
        }
        super::log("[codes] created the keyring item");
        Ok(State::Open(derive(password.as_bytes())))
    };
    open().unwrap_or_else(|e| match e {
        Problem::PromptNeeded => locked("the keyring wants your OK"),
        // Only the kind: a message could hold what was asked for.
        Problem::Failed(e) => {
            super::log(&format!("[codes] no keyring: {}", if matches!(e, zbus::Error::MethodError(..)) { "refused" } else { "no answer" }));
            State::Missing
        }
    })
}

fn seal(key: &Key, plain: &[u8]) -> Vec<u8> {
    cbc::Encryptor::<aes::Aes128>::new(key.into(), &IV.into()).encrypt_padded_vec_mut::<Pkcs7>(plain)
}

fn unseal(key: &Key, sealed: &[u8]) -> Result<String> {
    let plain = cbc::Decryptor::<aes::Aes128>::new(key.into(), &IV.into()).decrypt_padded_vec_mut::<Pkcs7>(sealed);
    Ok(String::from_utf8(plain.map_err(|_| anyhow!("encrypted with another key"))?)?)
}

impl Cipher for SafeStorage {
    fn available(&self) -> bool {
        matches!(self.state(), State::Open(_))
    }

    fn locked(&self) -> bool {
        self.state() == State::Locked
    }

    /// Asks the keyring again, with its dialog, at most every 20 s.
    fn unlock(&self) {
        if matches!(self.state(), State::Open(_) | State::Opening) {
            return;
        }
        let mut asked = self.0.asked.lock().unwrap();
        if asked.is_none_or(|at| at.elapsed() >= Duration::from_secs(20)) {
            *asked = Some(Instant::now());
            self.look(true);
        }
    }

    fn problem(&self) -> String {
        if self.locked() { "Keyring locked: unlock it, then reopen Codes." } else { "No system keyring — codes can’t be stored." }.into()
    }

    fn encrypt(&self, plain: &str) -> Result<Vec<u8>> {
        Ok([b"v11".as_slice(), &seal(&self.key()?, plain.as_bytes())].concat())
    }

    fn decrypt(&self, blob: &[u8]) -> Result<String> {
        if let Some(sealed) = blob.strip_prefix(b"v11") {
            unseal(&self.key()?, sealed)
        } else if let Some(sealed) = blob.strip_prefix(b"v10") {
            // Chromium's hard-coded key, read but never written. On Windows v10 is something else:
            // made on another computer.
            unseal(&derive(b"peanuts"), sealed)
        } else {
            bail!("not a safeStorage blob")
        }
    }
}

#[cfg(test)]
pub(super) mod tests {
    use super::*;

    fn hex(h: &str) -> Vec<u8> {
        (0..h.len()).step_by(2).map(|i| u8::from_str_radix(&h[i..i + 2], 16).unwrap()).collect()
    }

    fn with(state: State) -> SafeStorage {
        SafeStorage(Arc::new(Shared { state: Mutex::new(state), opened: Condvar::new(), asked: Mutex::new(None), application: "clippy".into() }))
    }

    pub fn with_password(p: &str) -> SafeStorage {
        with(State::Open(derive(p.as_bytes())))
    }

    /// What `open` finds on this bus.
    pub fn opened(conn: &Connection, application: &str, prompt: bool) -> SafeStorage {
        with(open_key(conn, application, prompt))
    }

    /// 0.5's vectors (`safe_storage_test.dart`), made with openssl.
    #[test]
    fn reads_electrons_blobs() {
        let s = with_password("testpassword");
        assert_eq!(derive(b"testpassword").as_slice(), hex("dc6f1515028e28d4ad95080420e735ff"));
        let blob = [b"v11".to_vec(), hex("e7434c352d12e314e70eab24d83e103b6fd0e47967e7f4a47502b01619dfb1fc")].concat();
        assert_eq!(s.decrypt(&blob).unwrap(), "JBSWY3DPEHPK3PXP");
        assert_eq!(s.encrypt("JBSWY3DPEHPK3PXP").unwrap(), blob);
        assert_eq!(s.decrypt(&s.encrypt("GEZDGNBVGY3TQOJQ").unwrap()).unwrap(), "GEZDGNBVGY3TQOJQ");
        let v10 = [b"v10".to_vec(), hex("c02d9171c4feccb1b8f6dc8cd949a37dade7a0cf7ac4c77479ef60d657096d13")].concat();
        assert_eq!(s.decrypt(&v10).unwrap(), "GEZDGNBVGY3TQOJQ");
        assert!(with_password("other").decrypt(&blob).is_err());
        assert!(s.decrypt(b"v1").is_err());
        assert!(s.decrypt(b"v11short").is_err());
    }

    #[test]
    fn without_a_key_nothing_is_stored() {
        let s = with_password("x");
        *s.0.state.lock().unwrap() = State::Missing;
        assert!(!s.available() && !s.locked());
        assert_eq!(s.problem(), "No system keyring — codes can’t be stored.");
        assert!(s.encrypt("x").is_err());
        *s.0.state.lock().unwrap() = State::Locked;
        assert!(!s.available() && s.locked());
        assert_eq!(s.problem(), "Keyring locked: unlock it, then reopen Codes.");
    }
}
