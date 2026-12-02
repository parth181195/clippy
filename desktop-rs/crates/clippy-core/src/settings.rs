//! User settings. Stored as string rows in the `settings` table with the same keys and value
//! formats as the Electron app (`desktop/electron/ipc.ts` saveSettings / applySetting), so one
//! database serves both.

use rusqlite::{Connection, params};
use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Settings {
    pub theme: String,
    pub layout: String,
    pub density: String,
    pub accent: String,
    pub panel_position: String,
    pub hotkey_panel: String,
    pub hotkey_paste_last: String,
    pub hotkey_incognito: String,
    /// Empty = not bound.
    pub hotkey_pick_color: String,
    /// Empty = not bound. Opens the panel straight into the Codes view.
    pub hotkey_codes: String,
    pub history_size: i64,
    pub polling_ms: i64,
    pub sound_on_copy: bool,
    pub notifications_on_copy: bool,
    pub link_previews_enabled: bool,
    pub auto_sync_outgoing: bool,
    pub auto_sync_incoming: bool,
    pub incognito_auto_disable_secs: i64,
    pub autostart: bool,
    pub window_transparent: bool,
    pub error_reporting: bool,
    /// 2FA: wipe the clipboard 30 s after pasting/copying a code (if it still holds it).
    pub codes_clear_clipboard: bool,
    /// 2FA: blur codes until a card is focused or hovered.
    pub codes_mask: bool,
    /// 2FA: show the next code during the last 5 s of each period.
    pub codes_show_next: bool,
    /// Skip clipboard content flagged by password managers.
    pub skip_sensitive: bool,
    /// Check GitHub Releases for a newer version once a day.
    pub auto_update_check: bool,
}

/// Per-OS hotkey defaults, used for keys that have no row yet.
pub struct DefaultHotkeys {
    pub panel: &'static str,
    pub paste_last: &'static str,
    pub incognito: &'static str,
}

impl DefaultHotkeys {
    pub fn for_this_os() -> DefaultHotkeys {
        if cfg!(windows) {
            // Matches Win+V's own feel; the Electron Windows adapter's defaults.
            DefaultHotkeys { panel: "Ctrl+Shift+V", paste_last: "Ctrl+Alt+V", incognito: "Ctrl+Shift+I" }
        } else {
            DefaultHotkeys { panel: "Ctrl+Alt+Shift+V", paste_last: "Ctrl+Alt+V", incognito: "Ctrl+Shift+I" }
        }
    }
}

impl Default for Settings {
    /// `DEFAULT_SETTINGS` in ipc-types.ts, with this OS's hotkeys.
    fn default() -> Self {
        let hk = DefaultHotkeys::for_this_os();
        Settings {
            theme: "auto".into(),
            layout: "cards".into(),
            density: "comfortable".into(),
            accent: "#E95678".into(),
            panel_position: "bottom".into(),
            hotkey_panel: hk.panel.into(),
            hotkey_paste_last: hk.paste_last.into(),
            hotkey_incognito: hk.incognito.into(),
            hotkey_pick_color: String::new(),
            hotkey_codes: String::new(),
            history_size: 500,
            polling_ms: 300,
            sound_on_copy: true,
            notifications_on_copy: false,
            link_previews_enabled: false,
            auto_sync_outgoing: true,
            auto_sync_incoming: true,
            incognito_auto_disable_secs: 300,
            autostart: true,
            window_transparent: true,
            error_reporting: true,
            codes_clear_clipboard: true,
            codes_mask: false,
            codes_show_next: true,
            skip_sensitive: true,
            auto_update_check: false,
        }
    }
}

/// Electron writes booleans as `String(b)` and reads them back with `=== 'true'`.
fn bool_str(b: bool) -> String {
    if b { "true" } else { "false" }.to_string()
}

/// Electron's `parseInt(value, 10) || fallback`: leading digits count, 0 and junk fall back.
fn parse_int_or(value: &str, fallback: i64) -> i64 {
    let t = value.trim_start();
    let (sign, digits) = match t.strip_prefix('-') {
        Some(rest) => (-1, rest),
        None => (1, t.strip_prefix('+').unwrap_or(t)),
    };
    let end = digits.find(|c: char| !c.is_ascii_digit()).unwrap_or(digits.len());
    match digits[..end].parse::<i64>() {
        Ok(0) | Err(_) => fallback,
        Ok(n) => sign * n,
    }
}

impl Settings {
    fn apply(&mut self, key: &str, value: &str) {
        let v = value.to_string();
        match key {
            "theme" => self.theme = v,
            "layout" => self.layout = v,
            "density" => self.density = v,
            "accent" => self.accent = v,
            "panel_position" => self.panel_position = v,
            "hotkey_panel" => self.hotkey_panel = v,
            "hotkey_paste_last" => self.hotkey_paste_last = v,
            "hotkey_incognito" => self.hotkey_incognito = v,
            "history_size" => self.history_size = parse_int_or(value, self.history_size),
            "polling_ms" => self.polling_ms = parse_int_or(value, self.polling_ms),
            "sound_on_copy" => self.sound_on_copy = value == "true",
            "notifications_on_copy" => self.notifications_on_copy = value == "true",
            "link_previews_enabled" => self.link_previews_enabled = value == "true",
            "auto_sync_outgoing" => self.auto_sync_outgoing = value == "true",
            "auto_sync_incoming" => self.auto_sync_incoming = value == "true",
            "incognito_auto_disable_secs" => {
                self.incognito_auto_disable_secs = parse_int_or(value, self.incognito_auto_disable_secs)
            }
            "autostart" => self.autostart = value == "true",
            "window_transparent" => self.window_transparent = value == "true",
            // Electron's applySetting never reads `error_reporting` back (it always ends up at
            // its default), but saves it; we read it so the toggle sticks.
            "error_reporting" => self.error_reporting = value == "true",
            "codes_clear_clipboard" => self.codes_clear_clipboard = value == "true",
            "codes_mask" => self.codes_mask = value == "true",
            "codes_show_next" => self.codes_show_next = value == "true",
            "hotkey_pick_color" => self.hotkey_pick_color = v,
            "hotkey_codes" => self.hotkey_codes = v,
            "skip_sensitive" => self.skip_sensitive = value == "true",
            "auto_update_check" => self.auto_update_check = value == "true",
            _ => {}
        }
    }

    fn pairs(&self) -> Vec<(&'static str, String)> {
        vec![
            ("theme", self.theme.clone()),
            ("layout", self.layout.clone()),
            ("density", self.density.clone()),
            ("accent", self.accent.clone()),
            ("panel_position", self.panel_position.clone()),
            ("hotkey_panel", self.hotkey_panel.clone()),
            ("hotkey_paste_last", self.hotkey_paste_last.clone()),
            ("hotkey_incognito", self.hotkey_incognito.clone()),
            ("history_size", self.history_size.to_string()),
            ("polling_ms", self.polling_ms.to_string()),
            ("sound_on_copy", bool_str(self.sound_on_copy)),
            ("notifications_on_copy", bool_str(self.notifications_on_copy)),
            ("link_previews_enabled", bool_str(self.link_previews_enabled)),
            ("auto_sync_outgoing", bool_str(self.auto_sync_outgoing)),
            ("auto_sync_incoming", bool_str(self.auto_sync_incoming)),
            ("incognito_auto_disable_secs", self.incognito_auto_disable_secs.to_string()),
            ("autostart", bool_str(self.autostart)),
            ("window_transparent", bool_str(self.window_transparent)),
            ("error_reporting", bool_str(self.error_reporting)),
            ("codes_clear_clipboard", bool_str(self.codes_clear_clipboard)),
            ("codes_mask", bool_str(self.codes_mask)),
            ("codes_show_next", bool_str(self.codes_show_next)),
            ("hotkey_pick_color", self.hotkey_pick_color.clone()),
            ("hotkey_codes", self.hotkey_codes.clone()),
            ("skip_sensitive", bool_str(self.skip_sensitive)),
            ("auto_update_check", bool_str(self.auto_update_check)),
        ]
    }

    /// Defaults, overlaid with every stored row.
    pub fn load(conn: &Connection) -> rusqlite::Result<Settings> {
        let mut s = Settings::default();
        let mut stmt = conn.prepare("SELECT key, value FROM settings")?;
        let rows = stmt.query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)))?;
        for row in rows {
            let (k, v) = row?;
            s.apply(&k, &v);
        }
        Ok(s)
    }

    /// Writes every key in one transaction, as Electron's saveSettings does.
    pub fn save(&self, conn: &mut Connection) -> rusqlite::Result<()> {
        let tx = conn.transaction()?;
        {
            let mut upsert = tx.prepare("INSERT OR REPLACE INTO settings(key, value) VALUES (?, ?)")?;
            for (k, v) in self.pairs() {
                upsert.execute(params![k, v])?;
            }
        }
        tx.commit()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parse_int_matches_js_parse_int_or_fallback() {
        assert_eq!(parse_int_or("500", 1), 500);
        assert_eq!(parse_int_or("120px", 1), 120);
        assert_eq!(parse_int_or("  42", 1), 42);
        assert_eq!(parse_int_or("0", 7), 7); // `0 || 7` in JS
        assert_eq!(parse_int_or("abc", 7), 7);
        assert_eq!(parse_int_or("", 7), 7);
        assert_eq!(parse_int_or("-5", 7), -5);
    }

    #[test]
    fn round_trips_through_the_table() {
        let mut conn = Connection::open_in_memory().unwrap();
        conn.execute_batch("CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);").unwrap();
        let mut s = Settings::default();
        s.theme = "oled".into();
        s.history_size = 1234;
        s.codes_mask = true;
        s.hotkey_codes = "Ctrl+Alt+C".into();
        s.save(&mut conn).unwrap();
        assert_eq!(Settings::load(&conn).unwrap(), s);
    }

    #[test]
    fn unknown_and_missing_keys_keep_defaults() {
        let conn = Connection::open_in_memory().unwrap();
        conn.execute_batch(
            "CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);
             INSERT INTO settings VALUES ('update_info', '{}'), ('sound_on_copy', 'false');",
        )
        .unwrap();
        let s = Settings::load(&conn).unwrap();
        assert!(!s.sound_on_copy);
        assert_eq!(s.history_size, 500);
    }
}
