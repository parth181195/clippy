//! Just enough of the freedesktop Secret Service to hold Clippy's key: search, unlock, read and
//! create an item, in a plain session over the session bus (the item libsecret, and so Chromium,
//! uses). Port of 0.5's `codes/secret_service.dart`.

use std::collections::HashMap;
use std::time::Duration;

use zbus::blocking::Connection;
use zbus::zvariant::{ObjectPath, OwnedObjectPath, OwnedValue, Value};

use super::bus;

const NAME: &str = "org.freedesktop.secrets";
const ROOT: &str = "/org/freedesktop/secrets";
const SERVICE: &str = "org.freedesktop.Secret.Service";
const COLLECTION: &str = "org.freedesktop.Secret.Collection";
const PROMPT: &str = "org.freedesktop.Secret.Prompt";
/// How long a dialog may stay open: someone is typing.
const PROMPT_TIMEOUT: Duration = Duration::from_secs(120);

pub enum Problem {
    /// The service wants the person's OK (a dialog) before it stores anything.
    PromptNeeded,
    Failed(zbus::Error),
}

impl<E: Into<zbus::Error>> From<E> for Problem {
    fn from(e: E) -> Problem {
        Problem::Failed(e.into())
    }
}

type Secret = (OwnedObjectPath, Vec<u8>, Vec<u8>, String);

pub struct SecretService<'a> {
    conn: &'a Connection,
    session: OwnedObjectPath,
    /// The keyring's own dialogs may be shown: the person has just opened Codes.
    prompt: bool,
}

impl<'a> SecretService<'a> {
    pub fn open(conn: &'a Connection, prompt: bool) -> Result<SecretService<'a>, Problem> {
        let r = conn.call_method(Some(NAME), ROOT, Some(SERVICE), "OpenSession", &("plain", Value::from("")))?;
        let (_, session): (OwnedValue, OwnedObjectPath) = r.body().deserialize()?;
        Ok(SecretService { conn, session, prompt })
    }

    /// Items whose attributes match, unlocked if they were locked, and how many stayed locked.
    pub fn search(&self, schema: &str, application: &str) -> Result<(Vec<OwnedObjectPath>, usize), Problem> {
        let attributes = HashMap::from([("xdg:schema", schema), ("application", application)]);
        let r = self.conn.call_method(Some(NAME), ROOT, Some(SERVICE), "SearchItems", &(attributes,))?;
        let (mut unlocked, locked): (Vec<OwnedObjectPath>, Vec<OwnedObjectPath>) = r.body().deserialize()?;
        let mut still = 0;
        if !locked.is_empty() {
            let opened = self.unlock(&locked)?;
            still = locked.len().saturating_sub(opened.len());
            unlocked.extend(opened);
        }
        Ok((unlocked, still))
    }

    /// What unlocked at once, plus what the dialog unlocked.
    pub fn unlock(&self, paths: &[OwnedObjectPath]) -> Result<Vec<OwnedObjectPath>, Problem> {
        let r = self.conn.call_method(Some(NAME), ROOT, Some(SERVICE), "Unlock", &(paths,))?;
        let (mut opened, prompt): (Vec<OwnedObjectPath>, OwnedObjectPath) = r.body().deserialize()?;
        if self.prompt
            && prompt.as_str() != "/"
            && let Some(result) = self.run_prompt(&prompt)
        {
            opened.extend(Vec::<OwnedObjectPath>::try_from(result).unwrap_or_default());
        }
        Ok(opened)
    }

    /// The dialog's result; None when it was dismissed or left open too long.
    fn run_prompt(&self, prompt: &OwnedObjectPath) -> Option<OwnedValue> {
        let done = bus::signal_after(self.conn, NAME, prompt.as_str(), PROMPT, "Completed", PROMPT_TIMEOUT, |c| {
            c.call_method(Some(NAME), prompt.as_str(), Some(PROMPT), "Prompt", &("",)).map(|_| ())
        })?;
        let (dismissed, result): (bool, OwnedValue) = done.body().deserialize().ok()?;
        (!dismissed).then_some(result)
    }

    /// The default collection; None when there isn't one.
    pub fn default_collection(&self) -> Result<Option<OwnedObjectPath>, Problem> {
        let r = self.conn.call_method(Some(NAME), ROOT, Some(SERVICE), "ReadAlias", &("default",))?;
        let path: OwnedObjectPath = r.body().deserialize()?;
        Ok((path.as_str() != "/").then_some(path))
    }

    /// Some services (KeePassXC) answer a search with nothing while locked: read before creating.
    pub fn is_locked(&self, collection: &OwnedObjectPath) -> Result<bool, Problem> {
        let r = self.conn.call_method(Some(NAME), collection, Some("org.freedesktop.DBus.Properties"), "Get", &(COLLECTION, "Locked"))?;
        let locked: OwnedValue = r.body().deserialize()?;
        Ok(bool::try_from(locked).map_err(zbus::Error::from)?)
    }

    pub fn secret_of(&self, item: &OwnedObjectPath) -> Result<Option<Vec<u8>>, Problem> {
        let r = self.conn.call_method(Some(NAME), ROOT, Some(SERVICE), "GetSecrets", &(vec![item], &self.session))?;
        let mut found: HashMap<OwnedObjectPath, Secret> = r.body().deserialize()?;
        Ok(found.remove(item).map(|(_, _, value, _)| value))
    }

    /// Stores `value`. A service that asks first (KeePassXC does every time) runs its dialog only
    /// when that's allowed; otherwise nothing is stored.
    pub fn create(&self, collection: &OwnedObjectPath, label: &str, schema: &str, application: &str, value: &[u8]) -> Result<OwnedObjectPath, Problem> {
        let attributes = HashMap::from([("xdg:schema", schema), ("application", application)]);
        let properties = HashMap::from([
            ("org.freedesktop.Secret.Item.Label", Value::from(label)),
            ("org.freedesktop.Secret.Item.Attributes", Value::from(attributes)),
        ]);
        let secret = (&self.session, Vec::<u8>::new(), value, "text/plain");
        let r = self.conn.call_method(Some(NAME), collection, Some(COLLECTION), "CreateItem", &(properties, secret, false))?;
        let (item, prompt): (OwnedObjectPath, OwnedObjectPath) = r.body().deserialize()?;
        if item.as_str() != "/" {
            return Ok(item);
        }
        if !self.prompt || prompt.as_str() == "/" {
            return Err(Problem::PromptNeeded);
        }
        let made = self.run_prompt(&prompt).and_then(|v| ObjectPath::try_from(v).ok().map(OwnedObjectPath::from));
        made.filter(|p| p.as_str() != "/").ok_or(Problem::PromptNeeded)
    }
}
