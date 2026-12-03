//! Which Clippy this is, decided when it's built: `CLIPPY_RELEASE=stable` is the real one,
//! `CLIPPY_RELEASE=preview` an installable one with its own everything, and anything built without
//! it is the development one. Only stable opens the profile the other Clippys use.

use std::path::{Path, PathBuf};

use anyhow::{Context as _, Result, bail};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Channel {
    Dev,
    Preview,
    Stable,
}

const fn same(a: &str, b: &str) -> bool {
    let (a, b) = (a.as_bytes(), b.as_bytes());
    if a.len() != b.len() {
        return false;
    }
    let mut i = 0;
    while i < a.len() {
        if a[i] != b[i] {
            return false;
        }
        i += 1;
    }
    true
}

pub const CHANNEL: Channel = match option_env!("CLIPPY_RELEASE") {
    None => Channel::Dev,
    Some(v) if same(v, "stable") => Channel::Stable,
    Some(v) if same(v, "preview") => Channel::Preview,
    Some(_) => panic!("CLIPPY_RELEASE is stable or preview"),
};

impl Channel {
    /// The folder under `%APPDATA%`, Electron's `userData` for stable.
    pub fn folder(self) -> &'static str {
        match self {
            Channel::Dev => "clippy-dev",
            Channel::Preview => "clippy-preview",
            Channel::Stable => "clippy",
        }
    }

    /// Windows' name for the app (toasts, the taskbar, the Start menu shortcut).
    pub fn app_id(self) -> &'static str {
        match self {
            Channel::Dev => "io.clippy.app.dev",
            Channel::Preview => "io.clippy.app.preview",
            Channel::Stable => "io.clippy.app",
        }
    }

    pub fn name(self) -> &'static str {
        match self {
            Channel::Preview => "Clippy Preview",
            _ => "Clippy",
        }
    }

    /// Single instance: one Clippy for each profile.
    #[cfg(any(windows, test))]
    pub fn instance(self) -> &'static str {
        match self {
            Channel::Dev => "ClippyDev",
            Channel::Preview => "ClippyPreview",
            Channel::Stable => "Clippy",
        }
    }

    /// The session bus name (Linux): the GNOME extension and the shortcuts call stable's.
    #[cfg(target_os = "linux")]
    pub fn bus_name(self) -> &'static str {
        match self {
            Channel::Dev => "io.clippy.App.Dev",
            Channel::Preview => "io.clippy.App.Preview",
            Channel::Stable => "io.clippy.App",
        }
    }

    /// The login `Run` value.
    pub fn run_value(self) -> &'static str {
        match self {
            Channel::Dev => "Clippy (dev)",
            Channel::Preview => "Clippy Preview",
            Channel::Stable => "Clippy",
        }
    }
}

/// `%APPDATA%\<folder>`, or `~/.config/<folder>`: `clippy\clippy.db` is inside, and on Windows
/// `Local State` with the codes' key.
pub fn user_data() -> Option<PathBuf> {
    let base = if cfg!(windows) {
        std::env::var_os("APPDATA").map(PathBuf::from)
    } else {
        let set = |k| std::env::var_os(k).filter(|v| !v.is_empty()).map(PathBuf::from);
        set("XDG_CONFIG_HOME").or_else(|| Some(set("HOME")?.join(".config")))
    };
    base.map(|b| b.join(CHANNEL.folder()))
}

/// The isolated test session (`desktop_flutter/tool/it`): no crash reports, no update check.
pub fn isolated() -> bool {
    std::env::var("CLIPPY_ISOLATED").is_ok_and(|v| v == "1")
}

pub fn db_path() -> Option<PathBuf> {
    user_data().map(|d| d.join("clippy").join("clippy.db"))
}

/// A dev switch's value; only the development build has them.
pub fn dev_var(name: &str) -> Option<String> {
    if CHANNEL == Channel::Dev { std::env::var(name).ok() } else { None }
}

/// Before the real profile is opened: not while Electron's Clippy has it, and the first time, only
/// after its history is copied beside it.
pub fn prepare(user_data: &Path) -> Result<()> {
    // On Linux the bus name has already said whether another Clippy is running.
    if cfg!(windows) && in_use(&user_data.join("lockfile")) {
        bail!("another Clippy is running; quit it first");
    }
    back_up(&user_data.join("clippy"))
}

/// Chromium holds `lockfile` open, unshared, while it runs.
fn in_use(lock: &Path) -> bool {
    lock.exists() && std::fs::OpenOptions::new().write(true).open(lock).is_err()
}

/// Keeps `clippy.db` as it was before this app first opened it, with what SQLite hasn't yet folded
/// in. Whole or not at all: the marker is the last thing written.
fn back_up(dir: &Path) -> Result<()> {
    let db = dir.join("clippy.db");
    let kept = dir.join("before-rust");
    let done = kept.join("done");
    if !db.exists() || done.exists() {
        return Ok(());
    }
    std::fs::create_dir_all(&kept).context("making a place for the backup")?;
    for name in ["clippy.db", "clippy.db-wal"] {
        let from = dir.join(name);
        if from.exists() {
            std::fs::copy(&from, kept.join(name)).with_context(|| format!("backing up {name}"))?;
        }
    }
    std::fs::write(done, b"").context("finishing the backup")?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp(name: &str) -> PathBuf {
        let d = std::env::temp_dir().join(format!("clippy-profile-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&d);
        std::fs::create_dir_all(d.join("clippy")).unwrap();
        d
    }

    #[test]
    fn channels_share_nothing() {
        let all = [Channel::Dev, Channel::Preview, Channel::Stable];
        for f in [Channel::folder, Channel::app_id, Channel::instance, Channel::run_value] {
            let mut v: Vec<&str> = all.iter().map(|c| f(*c)).collect();
            v.sort();
            v.dedup();
            assert_eq!(v.len(), 3, "{v:?}");
        }
        assert_eq!(Channel::Stable.folder(), "clippy");
        assert_eq!(Channel::Stable.app_id(), "io.clippy.app");
    }

    #[test]
    fn a_profile_is_backed_up_once() {
        let d = temp("backup");
        let kept = d.join("clippy").join("before-rust");
        prepare(&d).unwrap();
        assert!(!kept.exists(), "nothing to keep yet");
        std::fs::write(d.join("clippy/clippy.db"), b"one").unwrap();
        std::fs::write(d.join("clippy/clippy.db-wal"), b"wal").unwrap();
        prepare(&d).unwrap();
        std::fs::write(d.join("clippy/clippy.db"), b"two").unwrap();
        prepare(&d).unwrap();
        assert_eq!(std::fs::read(kept.join("clippy.db")).unwrap(), b"one");
        assert_eq!(std::fs::read(kept.join("clippy.db-wal")).unwrap(), b"wal");
        std::fs::remove_dir_all(d).unwrap();
    }

    #[cfg(windows)]
    #[test]
    fn not_while_electron_holds_the_profile() {
        use std::os::windows::fs::OpenOptionsExt;
        let d = temp("lock");
        let lock = d.join("lockfile");
        let held = std::fs::OpenOptions::new().write(true).create(true).truncate(true).share_mode(0).open(&lock).unwrap();
        assert!(prepare(&d).is_err());
        drop(held);
        prepare(&d).unwrap();
        std::fs::remove_dir_all(d).unwrap();
    }
}
