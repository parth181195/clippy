//! Clippy's global shortcuts as GNOME *custom* keyboard shortcuts that call `io.clippy.App` over
//! D-Bus. Port of 0.5's `gnome_shortcuts.dart` (v0.4.2 `gnome-shortcut.ts`): the same paths, names,
//! commands and order, so each app keeps the others' bindings working.

use std::process::Command;
use std::sync::Mutex;
use std::sync::mpsc::{Sender, channel};
use std::time::Duration;

use anyhow::{Result, bail};

const BASE: &str = "/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/clippy-";
const PARENT: &str = "org.gnome.settings-daemon.plugins.media-keys";
const CUSTOM: &str = "org.gnome.settings-daemon.plugins.media-keys.custom-keybinding";

/// Each action and the method it calls, in v0.4.2's order; an empty chord removes an optional one.
const ACTIONS: [(&str, &str, bool); 6] = [
    ("toggle", "TogglePanel", false),
    ("paste-last", "PasteLast", false),
    ("toggle-incognito", "ToggleIncognito", false),
    ("pick-color", "PickColor", true),
    ("codes", "OpenCodes", true),
    ("screenshot", "TakeScreenshot", true),
];

/// The shell's and the window manager's own chords.
const OTHERS: [(&str, &str); 4] = [
    ("org.gnome.desktop.wm.keybindings", "GNOME"),
    ("org.gnome.shell.keybindings", "GNOME Shell"),
    ("org.gnome.mutter.keybindings", "GNOME"),
    ("org.gnome.settings-daemon.plugins.media-keys", "GNOME"),
];

/// A chord per action name (`ACTIONS`).
pub type Chords = Vec<(&'static str, String)>;

fn path_for(action: &str) -> String {
    format!("{BASE}{action}/")
}

/// Our own paths, current or from older builds.
fn is_ours(path: &str) -> bool {
    path.contains("/custom-keybindings/clippy")
}

/// `Ctrl+Alt+Shift+V` → `<Control><Alt><Shift>v`.
fn gnome_binding(chord: &str) -> String {
    let part = |p: &str| match p.trim().to_lowercase().as_str() {
        "ctrl" | "control" => "<Control>".to_string(),
        "alt" | "option" => "<Alt>".into(),
        "shift" => "<Shift>".into(),
        "super" | "meta" | "cmd" | "command" => "<Super>".into(),
        key => key.into(),
    };
    chord.split('+').map(part).collect()
}

/// `<Primary><Alt>t` and `<Alt><Control>T` → `alt+control+t`.
fn norm(binding: &str) -> String {
    let (mut mods, mut key, mut rest) = (Vec::new(), String::new(), binding);
    while let Some(open) = rest.find('<') {
        let Some(len) = rest[open..].find('>') else { break };
        key.push_str(&rest[..open]);
        let name = rest[open + 1..open + len].to_lowercase();
        let name = match name.as_str() {
            "primary" | "ctrl" => "control".to_string(),
            "meta" => "super".into(),
            _ => name,
        };
        if !mods.contains(&name) {
            mods.push(name);
        }
        rest = &rest[open + len + 1..];
    }
    key.push_str(rest);
    mods.sort();
    mods.push(key.trim().to_lowercase());
    mods.join("+")
}

/// What's inside the single quotes.
fn quoted(s: &str) -> Vec<&str> {
    s.split('\'').skip(1).step_by(2).collect()
}

fn unquote(s: &str) -> &str {
    s.trim().trim_matches('\'')
}

fn gsettings(args: &[&str]) -> Result<String> {
    let out = Command::new("gsettings").args(args).output()?;
    if !out.status.success() {
        bail!("{}", String::from_utf8_lossy(&out.stderr).trim());
    }
    Ok(String::from_utf8_lossy(&out.stdout).trim().to_string())
}

struct Gnome<'a> {
    run: &'a dyn Fn(&[&str]) -> Result<String>,
    /// Long enough for gsd-media-keys to act on the blank before the restore.
    rearm: Duration,
}

impl Gnome<'_> {
    fn log(&self, m: &str) {
        super::log(&format!("[gnome-shortcut] {m}"));
    }

    fn list(&self) -> Vec<String> {
        let raw = (self.run)(&["get", PARENT, "custom-keybindings"]).unwrap_or_default();
        quoted(&raw).into_iter().map(str::to_string).collect()
    }

    fn set_list(&self, paths: &[String]) -> Result<()> {
        let all: Vec<String> = paths.iter().map(|p| format!("'{p}'")).collect();
        let value = if all.is_empty() { "@as []".to_string() } else { format!("[{}]", all.join(", ")) };
        (self.run)(&["set", PARENT, "custom-keybindings", &value]).map(drop)
    }

    fn set(&self, action: &str, key: &str, value: &str) -> Result<()> {
        (self.run)(&["set", &format!("{CUSTOM}:{}", path_for(action)), key, value]).map(drop)
    }

    /// Writes every chord. Without GNOME it says so and moves on.
    fn install_all(&self, chords: &Chords) {
        let purged = self.purge_legacy();
        for (action, method, optional) in ACTIONS {
            let chord = chords.iter().find(|(a, _)| *a == action).map_or("", |(_, c)| c.as_str());
            // An empty required chord is written empty, so an old binding doesn't stay live.
            if chord.is_empty() && optional {
                let list = self.list();
                let kept: Vec<String> = list.iter().filter(|p| **p != path_for(action)).cloned().collect();
                if kept.len() != list.len() {
                    let _ = self.set_list(&kept);
                }
            } else if let Err(e) = self.install(action, method, chord) {
                self.log(&format!("install {action} failed: {e}"));
            }
        }
        if purged {
            self.rearm(chords);
        }
    }

    fn install(&self, action: &str, method: &str, chord: &str) -> Result<()> {
        let mut list = self.list();
        if !list.contains(&path_for(action)) {
            list.push(path_for(action));
            self.set_list(&list)?;
        }
        let call = format!("gdbus call --session --dest io.clippy.App --object-path /io/clippy/App --method io.clippy.App.{method}");
        // Toggle doubles as "start Clippy": when nothing owns io.clippy.App it launches one.
        // gsd-media-keys spawns without a shell, hence sh -c.
        let command = if action == "toggle" { format!("sh -c '{call} >/dev/null 2>&1 || gtk-launch clippy'") } else { call };
        self.set(action, "name", &format!("Clippy: {action}"))?;
        self.set(action, "command", &command)?;
        self.set(action, "binding", &gnome_binding(chord))?;
        self.log(&format!("{action} → {chord} ({}) → io.clippy.App.{method}", gnome_binding(chord)));
        Ok(())
    }

    /// Older builds registered …/clippy/ and …/clippy-toggle/; left in place they bind the same
    /// chord twice and gsd-media-keys fails to grab it.
    fn purge_legacy(&self) -> bool {
        let current: Vec<String> = ACTIONS.iter().map(|(a, ..)| path_for(a)).collect();
        let (kept, gone): (Vec<String>, Vec<String>) = self.list().into_iter().partition(|p| !is_ours(p) || current.contains(p));
        if gone.is_empty() || self.set_list(&kept).is_err() {
            return false;
        }
        self.log(&format!("removed legacy bindings: {}", gone.join(", ")));
        true
    }

    /// gsd-media-keys grabs each shortcut when it starts and never retries one that failed; after a
    /// purge freed a chord, ours are blanked, and restored once it has seen that, so it grabs afresh.
    fn rearm(&self, chords: &Chords) {
        let live: Vec<_> = ACTIONS.iter().filter_map(|(a, ..)| chords.iter().find(|(b, c)| a == b && !c.is_empty())).collect();
        for (a, _) in &live {
            let _ = self.set(a, "binding", "");
        }
        std::thread::sleep(self.rearm);
        for (a, chord) in &live {
            if let Err(e) = self.set(a, "binding", &gnome_binding(chord)) {
                return self.log(&format!("re-arm failed: {e}"));
            }
        }
        self.log(&format!("re-armed {} after removing legacy bindings", live.iter().map(|(a, _)| *a).collect::<Vec<_>>().join(", ")));
    }

    fn conflict(&self, chord: &str) -> Option<String> {
        if chord.is_empty() {
            return None;
        }
        let want = norm(&gnome_binding(chord));
        for (schema, label) in OTHERS {
            // A schema this GNOME doesn't have has nothing.
            for line in (self.run)(&["list-recursively", schema]).unwrap_or_default().lines() {
                let mut words = line.splitn(3, char::is_whitespace);
                let (Some(_), Some(key), Some(value)) = (words.next(), words.next(), words.next()) else { continue };
                if quoted(value).iter().any(|b| norm(b) == want) {
                    let key = key.replace('-', " ");
                    let human = key[..1].to_uppercase() + &key[1..];
                    return Some(format!("Already used by “{human}” in {label}"));
                }
            }
        }
        for path in self.list().iter().filter(|p| !is_ours(p)) {
            let get = |key: &str| (self.run)(&["get", &format!("{CUSTOM}:{path}"), key]).unwrap_or_default();
            if norm(unquote(&get("binding"))) == want {
                return Some(format!("Already used by your shortcut “{}” in GNOME", unquote(&get("name"))));
            }
        }
        None
    }
}

/// Writes the chords (at start, and whenever one changes). Returns at once: installs run one at a
/// time, in order, on a thread of their own.
pub fn install(chords: Chords) {
    static QUEUE: Mutex<Option<Sender<Chords>>> = Mutex::new(None);
    let mut queue = QUEUE.lock().unwrap();
    let tx = queue.get_or_insert_with(|| {
        let (tx, rx) = channel::<Chords>();
        let _ = std::thread::Builder::new().name("gnome-shortcuts".into()).spawn(move || {
            let gnome = Gnome { run: &gsettings, rearm: Duration::from_millis(500) };
            rx.iter().for_each(|c| gnome.install_all(&c));
        });
        tx
    });
    let _ = tx.send(chords);
}

/// Who else in GNOME has `chord`, as a sentence. Slow: call it off the UI thread.
pub fn conflict(chord: &str) -> Option<String> {
    Gnome { run: &gsettings, rearm: Duration::ZERO }.conflict(chord)
}

#[cfg(test)]
mod tests {
    use std::cell::RefCell;
    use std::collections::BTreeMap;

    use super::*;

    /// gsettings in memory, and everything set, in order.
    #[derive(Default)]
    struct Fake {
        list: RefCell<String>,
        values: RefCell<BTreeMap<String, String>>,
        sets: RefCell<Vec<String>>,
    }

    impl Fake {
        fn run(&self, args: &[&str]) -> Result<String> {
            match args {
                ["get", PARENT, "custom-keybindings"] => Ok(self.list.borrow().clone()),
                ["set", PARENT, "custom-keybindings", v] => {
                    *self.list.borrow_mut() = v.to_string();
                    Ok(String::new())
                }
                ["set", path, key, v] => {
                    self.sets.borrow_mut().push(format!("{} {key} {v}", path.rsplit('/').nth(1).unwrap()));
                    self.values.borrow_mut().insert(format!("{path} {key}"), format!("'{v}'"));
                    Ok(String::new())
                }
                ["get", path, key] => Ok(self.values.borrow().get(&format!("{path} {key}")).cloned().unwrap_or_default()),
                ["list-recursively", "org.gnome.shell.keybindings"] => {
                    Ok("org.gnome.shell.keybindings toggle-message-tray ['<Super>v', '<Super>m']\norg.gnome.shell.keybindings x @as []".into())
                }
                _ => bail!("no such schema"),
            }
        }
    }

    fn with<T>(f: &Fake, g: impl FnOnce(&Gnome) -> T) -> T {
        let run = |a: &[&str]| f.run(a);
        g(&Gnome { run: &run, rearm: Duration::ZERO })
    }

    fn chords(codes: &str) -> Chords {
        let c = [("toggle", "Super+V"), ("paste-last", "Ctrl+Alt+V"), ("toggle-incognito", "Ctrl+Shift+I"), ("codes", codes)];
        c.map(|(a, c)| (a, c.to_string())).to_vec()
    }

    #[test]
    fn bindings_as_gnome_writes_them() {
        assert_eq!(gnome_binding("Ctrl+Alt+Shift+V"), "<Control><Alt><Shift>v");
        assert_eq!(gnome_binding("Super+F1"), "<Super>f1");
        assert_eq!(norm("<Primary><Alt>t"), norm("<Alt><Control>T"));
        assert_eq!(norm("<Primary><Alt>t"), "alt+control+t");
        assert_eq!(norm("Print"), "print");
    }

    #[test]
    fn a_first_start_then_a_cleared_chord() {
        let f = Fake { list: RefCell::new("@as []".into()), ..Default::default() };
        with(&f, |g| g.install_all(&chords("Ctrl+Alt+K")));
        let paths = |names: &[&str]| format!("[{}]", names.iter().map(|n| format!("'{BASE}{n}/'")).collect::<Vec<_>>().join(", "));
        assert_eq!(*f.list.borrow(), paths(&["toggle", "paste-last", "toggle-incognito", "codes"]));
        let sets = f.sets.borrow().clone();
        assert!(sets.contains(&"clippy-toggle binding <Super>v".to_string()));
        assert!(sets.iter().any(|s| s.starts_with("clippy-toggle command sh -c 'gdbus call") && s.ends_with("TogglePanel >/dev/null 2>&1 || gtk-launch clippy'")));
        assert!(!sets.iter().any(|s| s.ends_with("binding ")), "nothing to re-arm");
        with(&f, |g| g.install_all(&chords("")));
        assert_eq!(*f.list.borrow(), paths(&["toggle", "paste-last", "toggle-incognito"]));
    }

    #[test]
    fn legacy_bindings_go_and_ours_are_armed_again() {
        let legacy = "/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/clippy/";
        let other = "/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/custom0/";
        let f = Fake { list: RefCell::new(format!("['{legacy}', '{other}']")), ..Default::default() };
        with(&f, |g| g.install_all(&chords("")));
        assert!(!f.list.borrow().contains(legacy) && f.list.borrow().contains(other));
        let sets = f.sets.borrow().clone();
        let blank = sets.iter().position(|s| s == "clippy-toggle binding ").unwrap();
        assert!(sets[blank..].contains(&"clippy-toggle binding <Super>v".to_string()));
    }

    #[test]
    fn conflicts_say_who_has_it() {
        let f = Fake { list: RefCell::new("['/x/custom0/', '/org/custom-keybindings/clippy-toggle/']".into()), ..Default::default() };
        f.values.borrow_mut().insert(format!("{CUSTOM}:/x/custom0/ binding"), "'<Primary><Alt>t'".into());
        f.values.borrow_mut().insert(format!("{CUSTOM}:/x/custom0/ name"), "'Terminal'".into());
        assert_eq!(with(&f, |g| g.conflict("Super+V")).unwrap(), "Already used by “Toggle message tray” in GNOME Shell");
        assert_eq!(with(&f, |g| g.conflict("Ctrl+Alt+T")).unwrap(), "Already used by your shortcut “Terminal” in GNOME");
        assert_eq!(with(&f, |g| g.conflict("Ctrl+Alt+Shift+V")), None);
        assert_eq!(with(&f, |g| g.conflict("")), None);
    }
}
