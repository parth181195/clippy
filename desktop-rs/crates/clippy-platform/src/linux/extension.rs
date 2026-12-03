//! The GNOME extension, kept in step with the one this build ships. Port of 0.5's
//! `extension_upkeep.dart`.

use std::collections::HashMap;
use std::io;
use std::path::{Path, PathBuf};
use std::time::Duration;

use zbus::zvariant::OwnedValue;

use super::{bus, desktop};

const UUID: &str = "clippy@io.clippy";
const NOT_SHIPPED: [&str; 5] = ["Makefile", "README.md", "clippy.zip", ".git", "test"];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Sync {
    Installed,
    Updated,
    Current,
}

/// The files the extension ships, relative to `dir`.
fn shipped(dir: &Path) -> io::Result<Vec<PathBuf>> {
    fn walk(dir: &Path, rel: &Path, out: &mut Vec<PathBuf>) -> io::Result<()> {
        for e in std::fs::read_dir(dir)? {
            let e = e?;
            if NOT_SHIPPED.iter().any(|n| e.file_name() == *n) {
                continue;
            }
            let rel = rel.join(e.file_name());
            let kind = e.file_type()?;
            if kind.is_dir() {
                walk(&e.path(), &rel, out)?;
            } else if kind.is_file() {
                out.push(rel);
            }
        }
        Ok(())
    }
    let mut out = Vec::new();
    walk(dir, Path::new(""), &mut out)?;
    out.sort();
    Ok(out)
}

/// Copies the extension to `dest` unless every shipped file there already matches byte for byte.
fn sync_files(src: &Path, dest: &Path) -> io::Result<Sync> {
    let had = dest.join("metadata.json").exists();
    let files = shipped(src)?;
    let same = |rel: &PathBuf| std::fs::read(src.join(rel)).is_ok_and(|a| std::fs::read(dest.join(rel)).is_ok_and(|b| a == b));
    if had && files.iter().all(same) {
        return Ok(Sync::Current);
    }
    // The whole extension into a sibling folder, then swapped in: a copy that fails part-way leaves
    // the old one whole.
    let sibling = |suffix: &str| PathBuf::from(format!("{}.{suffix}", dest.display()));
    let (next, old) = (sibling("next"), sibling("old"));
    for d in [&next, &old] {
        if d.exists() {
            std::fs::remove_dir_all(d)?;
        }
    }
    let copy = || -> io::Result<()> {
        for rel in &files {
            let to = next.join(rel);
            std::fs::create_dir_all(to.parent().unwrap_or(&next))?;
            std::fs::write(to, std::fs::read(src.join(rel))?)?;
        }
        Ok(())
    };
    if let Err(e) = copy() {
        let _ = std::fs::remove_dir_all(&next);
        return Err(e);
    }
    if dest.exists() {
        std::fs::rename(dest, &old)?;
    }
    std::fs::rename(&next, dest)?;
    if old.exists() {
        std::fs::remove_dir_all(&old)?;
    }
    Ok(if had { Sync::Updated } else { Sync::Installed })
}

/// Beside the binary, as packaged.
fn bundled() -> Option<PathBuf> {
    let dir = std::env::current_exe().ok()?.parent()?.join("data/gnome-extension");
    dir.join("metadata.json").exists().then_some(dir)
}

fn env(k: &str) -> Option<String> {
    std::env::var(k).ok().filter(|v| !v.is_empty())
}

fn data_home() -> Option<PathBuf> {
    env("XDG_DATA_HOME").map(PathBuf::from).or_else(|| Some(PathBuf::from(env("HOME")?).join(".local/share")))
}

/// The installed extension's version-name: the person's copy, else the system's.
pub fn installed_version() -> Option<String> {
    let dirs = [data_home().map(|d| d.join("gnome-shell/extensions")), Some("/usr/share/gnome-shell/extensions".into())];
    dirs.into_iter().flatten().find_map(|dir| {
        let m: serde_json::Value = serde_json::from_slice(&std::fs::read(dir.join(UUID).join("metadata.json")).ok()?).ok()?;
        match &m["version-name"] {
            serde_json::Value::String(v) => Some(v.clone()),
            _ => m.get("version").map(|v| v.to_string()),
        }
    })
}

/// `50.1`, from `gnome-shell --version`; None off GNOME. Waits for it.
pub fn gnome_version() -> Option<String> {
    let out = std::process::Command::new("gnome-shell").arg("--version").output().ok()?;
    let out = String::from_utf8_lossy(&out.stdout);
    out.split_whitespace().find(|w| w.contains('.') && w.starts_with(|c: char| c.is_ascii_digit())).map(str::to_string)
}

fn shell_call(method: &str) -> Option<zbus::Message> {
    let conn = bus::session()?;
    conn.call_method(Some("org.gnome.Shell"), "/org/gnome/Shell", Some("org.gnome.Shell.Extensions"), method, &(UUID,)).ok()
}

/// GNOME's state for the extension; 1 is enabled. None until it knows of it.
fn state() -> Option<f64> {
    let info: HashMap<String, OwnedValue> = shell_call("GetExtensionInfo")?.body().deserialize().ok()?;
    let v = info.get("state")?;
    v.downcast_ref::<f64>().ok().or_else(|| v.downcast_ref::<u32>().ok().map(f64::from)).or_else(|| v.downcast_ref::<i32>().ok().map(f64::from))
}

/// On GNOME only: installs or updates the extension in the person's folder, then enables it live, as
/// Extension Manager does. An update asks for a re-login (the Shell keeps running the old code).
/// Takes seconds: call it on a thread of its own.
pub fn ensure() {
    if !env("XDG_CURRENT_DESKTOP").unwrap_or_default().to_uppercase().contains("GNOME") {
        return;
    }
    let Some(src) = bundled() else { return super::log("[gnome-ext] no bundled extension") };
    let Some(data) = data_home() else { return };
    let dest = data.join("gnome-shell/extensions").join(UUID);
    // A symlinked install (a checkout) is the person's own: enabled, never written over.
    if dest.is_symlink() {
        super::log("[gnome-ext] a linked install: left as it is");
    } else {
        match sync_files(&src, &dest) {
            Ok(Sync::Current) => {}
            Ok(r) => {
                super::log(&format!("[gnome-ext] {} from {}", if r == Sync::Updated { "updated" } else { "installed" }, src.display()));
                if r == Sync::Updated {
                    desktop::say("Log out and back in to finish updating Clippy", "Clippy’s GNOME extension was updated; GNOME loads the new version at your next login.");
                }
            }
            Err(e) => return super::log(&format!("[gnome-ext] copy failed: {e}")),
        }
    }
    // The Shell's file monitor needs a moment to see a fresh folder; then one try to enable it (an
    // extension GNOME rejects isn't retried).
    for _ in 0..10 {
        match state() {
            Some(1.0) => return,
            Some(_) => {
                let _ = shell_call("EnableExtension");
                if state() == Some(1.0) {
                    return super::log("[gnome-ext] enabled");
                }
                break;
            }
            None => std::thread::sleep(Duration::from_millis(500)),
        }
    }
    super::log("[gnome-ext] not enabled");
    desktop::say(
        "Enable the Clippy GNOME extension",
        "Open Extension Manager and turn on “Clippy” for the top-bar icon and app-aware capture — no logout needed.",
    );
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_whats_shipped_and_only_when_it_differs() {
        let dir = std::env::temp_dir().join(format!("clippy-ext-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let (src, dest) = (dir.join("src"), dir.join("to/clippy@io.clippy"));
        std::fs::create_dir_all(src.join("test")).unwrap();
        std::fs::create_dir_all(src.join("icons")).unwrap();
        for (f, c) in [("metadata.json", "{}"), ("extension.js", "a"), ("icons/x.svg", "<svg/>"), ("Makefile", "all:"), ("test/t.js", "t")] {
            std::fs::write(src.join(f), c).unwrap();
        }
        assert_eq!(sync_files(&src, &dest).unwrap(), Sync::Installed);
        assert!(dest.join("icons/x.svg").exists() && !dest.join("Makefile").exists() && !dest.join("test").exists());
        assert_eq!(sync_files(&src, &dest).unwrap(), Sync::Current);
        std::fs::write(dest.join("extension.js"), "old").unwrap();
        std::fs::write(dest.join("stale.js"), "gone in this version").unwrap();
        assert_eq!(sync_files(&src, &dest).unwrap(), Sync::Updated);
        assert_eq!(std::fs::read_to_string(dest.join("extension.js")).unwrap(), "a");
        assert!(!dest.join("stale.js").exists());
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
