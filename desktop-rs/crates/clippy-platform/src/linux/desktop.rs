//! Small desktop things: notifications, the copy sound, launch at login, installed password apps.
//! Ports of 0.5's `copy_feedback.dart`, `autostart.dart` and `password_apps.dart`.

use std::collections::HashMap;
use std::os::unix::fs::PermissionsExt as _;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

use anyhow::{Context as _, Result};
use zbus::zvariant::Value;

use super::bus;

/// A silent desktop notification. The icon is the theme's; `app_id` and `icon` are Windows'.
pub fn notify(_app_id: &str, name: &str, _icon: Option<&Path>, title: &str, body: &str) -> Result<()> {
    let conn = bus::session().context("no session bus")?;
    let hints = HashMap::from([("suppress-sound", Value::from(true))]);
    let to = "org.freedesktop.Notifications";
    let body = (name, 0u32, "clippy", title, body, Vec::<&str>::new(), hints, -1i32);
    conn.call_method(Some(to), "/org/freedesktop/Notifications", Some(to), "Notify", &body)?;
    Ok(())
}

/// The app's own word, not about a copy.
pub fn say(title: &str, body: &str) {
    if let Err(e) = notify("", "Clippy", None, title, body) {
        eprintln!("clippy: notification: {e:#}");
    }
}

/// Why the app can't start.
pub fn alert(title: &str, text: &str) {
    eprintln!("{title}: {text}");
    say(title, text);
}

/// Starts a program and leaves it; false when it isn't installed.
fn start(program: &str, args: &[&str]) -> bool {
    let quiet = Command::new(program).args(args).stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null()).spawn();
    let Ok(mut child) = quiet else { return false };
    std::thread::spawn(move || child.wait());
    true
}

/// The theme's "message" sound; then the bundled one through PulseAudio or PipeWire, then ALSA.
pub fn play_copy_sound() {
    let bundled = std::env::current_exe().ok().and_then(|e| Some(e.parent()?.join("data/copy.ogg"))).unwrap_or_default();
    let bundled = bundled.to_string_lossy();
    let _ = start("canberra-gtk-play", &["-i", "message"]) || start("paplay", &[&bundled]) || start("aplay", &[&bundled]);
}

// ── Launch at login ──

fn config_home() -> Option<PathBuf> {
    let set = |k| std::env::var_os(k).filter(|v| !v.is_empty()).map(PathBuf::from);
    set("XDG_CONFIG_HOME").or_else(|| Some(set("HOME")?.join(".config")))
}

/// "Clippy" → `clippy.desktop`, 0.5's and v0.4.2's own.
fn entry_path(name: &str) -> Result<PathBuf> {
    let file: String = name.to_lowercase().chars().filter(|c| c.is_ascii_alphanumeric() || *c == ' ').collect();
    Ok(config_home().context("no home folder")?.join("autostart").join(format!("{}.desktop", file.trim().replace(' ', "-"))))
}

/// The desktop entry spec's quoting: reserved characters quote the argument, and inside quotes `"`,
/// `` ` ``, `$` and `\` are escaped; `%` is doubled everywhere (it starts a field code).
fn exec_quoted(s: &str) -> String {
    let arg = s.replace('%', "%%");
    if !arg.chars().any(|c| c.is_whitespace() || r#""'\><~|&;$*?#()`"#.contains(c)) {
        return arg;
    }
    let mut out = String::from("\"");
    for c in arg.chars() {
        if "\"`$\\".contains(c) {
            out.push('\\');
        }
        out.push(c);
    }
    out + "\""
}

fn entry(name: &str, exe: &str) -> String {
    format!(
        "[Desktop Entry]\nType=Application\nName={name}\nComment=Clipboard manager\nExec={} --hidden\nIcon=clippy\n\
         X-GNOME-Autostart-enabled=true\nTerminal=false\nNoDisplay=false\n",
        exec_quoted(exe)
    )
}

/// Rewritten at every launch while on: a moved or upgraded binary stays right.
pub fn install_autostart(name: &str) -> Result<()> {
    let path = entry_path(name)?;
    std::fs::create_dir_all(path.parent().context("no folder")?)?;
    std::fs::write(&path, entry(name, &std::env::current_exe()?.to_string_lossy()))?;
    std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o644))?;
    Ok(())
}

pub fn uninstall_autostart(name: &str) -> Result<()> {
    match std::fs::remove_file(entry_path(name)?) {
        Err(e) if e.kind() != std::io::ErrorKind::NotFound => Err(e.into()),
        _ => Ok(()),
    }
}

// ── Password apps ──

const KNOWN: &[&str] = &[
    "keepass", "bitwarden", "1password", "protonpass", "proton-pass", "proton.pass", "me.proton.pass", "enpass", "keeper", "dashlane",
    "lastpass", "nordpass", "passbolt", "roboform", "seahorse", "gnome.secrets", "authenticator", "enteauth", "ente.auth", "ente_auth",
    "ente-auth", "io.ente.auth", "aegis", "otpclient", "yubico", "keyguard",
];

/// Installed password managers and authenticators: (name, app id). The id is the desktop id without
/// ".desktop", what the shell reports as the focused app and so what exclusions match.
pub fn password_apps() -> Vec<(String, String)> {
    let home = std::env::var("HOME").unwrap_or_default();
    let dirs = [
        "/usr/share/applications".to_string(),
        "/usr/local/share/applications".into(),
        "/var/lib/flatpak/exports/share/applications".into(),
        "/var/lib/snapd/desktop/applications".into(),
        format!("{home}/.local/share/applications"),
        format!("{home}/.local/share/flatpak/exports/share/applications"),
    ];
    password_apps_in(&dirs)
}

fn password_apps_in(dirs: &[String]) -> Vec<(String, String)> {
    let mut found: Vec<(String, String)> = Vec::new();
    for e in dirs.iter().filter_map(|d| std::fs::read_dir(d).ok()).flatten().flatten() {
        let file = e.file_name().to_string_lossy().into_owned();
        let Some(id) = file.strip_suffix(".desktop") else { continue };
        let lower = id.to_lowercase();
        if !KNOWN.iter().any(|k| lower.contains(k)) || found.iter().any(|(_, f)| f == id) {
            continue;
        }
        let text = std::fs::read_to_string(e.path()).unwrap_or_default();
        let has = |start: &str| text.lines().any(|l| l.starts_with(start));
        if has("NoDisplay=true") && !has("Exec=") {
            continue;
        }
        let name = text.lines().find_map(|l| l.strip_prefix("Name=")).map(str::trim).filter(|n| !n.is_empty()).unwrap_or(id);
        found.push((name.to_string(), id.to_string()));
    }
    found
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_login_entry_quotes_the_binary() {
        assert_eq!(exec_quoted("/opt/clippy/clippy"), "/opt/clippy/clippy");
        assert_eq!(exec_quoted("/home/a b/cli$ppy 5%"), "\"/home/a b/cli\\$ppy 5%%\"");
        assert!(entry("Clippy", "/opt/clippy/clippy").contains("\nExec=/opt/clippy/clippy --hidden\nIcon=clippy\n"));
        assert!(entry_path("Clippy").unwrap().ends_with("autostart/clippy.desktop"));
        assert!(entry_path("Clippy (dev)").unwrap().ends_with("autostart/clippy-dev.desktop"));
    }

    #[test]
    fn password_apps_from_their_desktop_files() {
        let dir = std::env::temp_dir().join(format!("clippy-apps-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        for (f, c) in [
            ("org.keepassxc.KeePassXC.desktop", "[Desktop Entry]\nName=KeePassXC\nExec=keepassxc\n"),
            ("io.ente.auth.desktop", "[Desktop Entry]\nExec=ente\n"),
            ("seahorse-x.desktop", "[Desktop Entry]\nName=Hidden\nNoDisplay=true\n"),
            ("firefox.desktop", "[Desktop Entry]\nName=Firefox\n"),
        ] {
            std::fs::write(dir.join(f), c).unwrap();
        }
        let d = dir.to_string_lossy().into_owned();
        let mut apps = password_apps_in(&[d.clone(), "/nonexistent".into(), d]);
        apps.sort();
        let want = [("KeePassXC", "org.keepassxc.KeePassXC"), ("io.ente.auth", "io.ente.auth")];
        assert_eq!(apps, want.map(|(n, i)| (n.to_string(), i.to_string())));
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
