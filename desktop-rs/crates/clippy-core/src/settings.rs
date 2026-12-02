//! User settings. Stored as string rows in the `settings` table with the keys and value formats
//! of Electron v0.4.2 and Clippy 0.5 (`desktop_flutter/lib/data/settings.dart`), so one database
//! serves all three apps: numbers as decimal text, booleans as 'true' / 'false'.

use rusqlite::{Connection, params};
use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Settings {
    pub theme: String,
    pub layout: String,
    pub density: String,
    /// Electron's accent row. Electron wrote its default Coral into every save, so on its own it
    /// can't mean the user chose it; `ui_accent` wins (see [`Settings::accent_rgb`]).
    pub accent: String,
    pub panel_position: String,
    pub hotkey_panel: String,
    pub hotkey_paste_last: String,
    pub hotkey_incognito: String,
    /// Empty = not bound.
    pub hotkey_pick_color: String,
    /// Empty = not bound. Opens the panel straight into the Codes view.
    pub hotkey_codes: String,
    /// Empty = not bound. Take a screenshot (0.5).
    pub hotkey_screenshot: String,
    /// Windows: Win+V opens Clippy while it runs. New here; the other apps ignore the row.
    pub win_v_opens: bool,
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
    /// 2FA: mask codes until selected.
    pub codes_mask: bool,
    /// 2FA: show the next code during the last 5 s of each period.
    pub codes_show_next: bool,
    /// Skip clipboard content flagged by password managers.
    pub skip_sensitive: bool,
    /// Check GitHub Releases for a newer version once a day.
    pub auto_update_check: bool,
    /// Onboarding tips seen, 0–3 (3 is done). 0.5.
    pub ui_tip_step: i64,
    /// The accent chosen in 0.5 or later; wins over `accent`. 0.5.
    pub ui_accent: Option<String>,
    /// The Settings section open last. 0.5.
    pub ui_settings_section: String,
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
            // The Electron Windows adapter's defaults.
            DefaultHotkeys { panel: "Ctrl+Shift+V", paste_last: "Ctrl+Alt+V", incognito: "Ctrl+Shift+I" }
        } else {
            DefaultHotkeys { panel: "Ctrl+Alt+Shift+V", paste_last: "Ctrl+Alt+V", incognito: "Ctrl+Shift+I" }
        }
    }
}

impl Default for Settings {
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
            hotkey_screenshot: String::new(),
            win_v_opens: false,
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
            ui_tip_step: 0,
            ui_accent: None,
            ui_settings_section: "general".into(),
        }
    }
}

/// The accent presets (0.5 `theme_choice.dart`): v0.4.2's values, so a choice saved by either
/// app means the same colour. Bone is no accent at all.
pub const ACCENT_PRESETS: [(&str, &str); 5] = [
    ("Bone", "#ECECF1"),
    ("Coral", "#E95678"),
    ("Indigo", "#7C7CFF"),
    ("Teal", "#5BC0BE"),
    ("Violet", "#C792EA"),
];

fn bool_str(b: bool) -> String {
    if b { "true" } else { "false" }.to_string()
}

/// Electron's `parseInt(value, 10) || fallback`: 0 and junk fall back too.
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
        let flag = value == "true";
        match key {
            "theme" => self.theme = v,
            "layout" => self.layout = v,
            "density" => self.density = v,
            "accent" => self.accent = v,
            "panel_position" => self.panel_position = v,
            "hotkey_panel" => self.hotkey_panel = v,
            "hotkey_paste_last" => self.hotkey_paste_last = v,
            "hotkey_incognito" => self.hotkey_incognito = v,
            "hotkey_pick_color" => self.hotkey_pick_color = v,
            "hotkey_codes" => self.hotkey_codes = v,
            "hotkey_screenshot" => self.hotkey_screenshot = v,
            "win_v_opens" => self.win_v_opens = flag,
            "history_size" => self.history_size = parse_int_or(value, self.history_size),
            "polling_ms" => self.polling_ms = parse_int_or(value, self.polling_ms),
            "sound_on_copy" => self.sound_on_copy = flag,
            "notifications_on_copy" => self.notifications_on_copy = flag,
            "link_previews_enabled" => self.link_previews_enabled = flag,
            "auto_sync_outgoing" => self.auto_sync_outgoing = flag,
            "auto_sync_incoming" => self.auto_sync_incoming = flag,
            "incognito_auto_disable_secs" => {
                self.incognito_auto_disable_secs = parse_int_or(value, self.incognito_auto_disable_secs)
            }
            "autostart" => self.autostart = flag,
            "window_transparent" => self.window_transparent = flag,
            // 0.5 reads this back (v0.4.2 saved it but never read it).
            "error_reporting" => self.error_reporting = flag,
            "codes_clear_clipboard" => self.codes_clear_clipboard = flag,
            "codes_mask" => self.codes_mask = flag,
            "codes_show_next" => self.codes_show_next = flag,
            "skip_sensitive" => self.skip_sensitive = flag,
            "auto_update_check" => self.auto_update_check = flag,
            "ui_tip_step" => self.ui_tip_step = value.trim().parse::<i64>().unwrap_or(0).clamp(0, 3),
            "ui_accent" => self.ui_accent = Some(v),
            "ui_settings_section" => self.ui_settings_section = v,
            _ => {}
        }
    }

    /// Every key, as 0.5's `toRows` writes them (`ui_accent` only once chosen).
    pub fn rows(&self) -> Vec<(&'static str, String)> {
        let mut rows = vec![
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
            ("hotkey_screenshot", self.hotkey_screenshot.clone()),
            ("win_v_opens", bool_str(self.win_v_opens)),
            ("skip_sensitive", bool_str(self.skip_sensitive)),
            ("auto_update_check", bool_str(self.auto_update_check)),
            ("ui_tip_step", self.ui_tip_step.to_string()),
            ("ui_settings_section", self.ui_settings_section.clone()),
        ];
        if let Some(a) = &self.ui_accent {
            rows.push(("ui_accent", a.clone()));
        }
        rows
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

    /// Writes only the keys that differ from `previous`, as 0.5's store does, so a save never
    /// resets a value another part of the app changed meanwhile (`ui_tip_step`).
    pub fn save_changed(&self, previous: &Settings, conn: &mut Connection) -> rusqlite::Result<()> {
        let before: std::collections::HashMap<&str, String> = previous.rows().into_iter().collect();
        let tx = conn.transaction()?;
        {
            let mut upsert = tx.prepare("INSERT OR REPLACE INTO settings(key, value) VALUES (?, ?)")?;
            for (k, v) in self.rows() {
                if before.get(k) != Some(&v) {
                    upsert.execute(params![k, v])?;
                }
            }
        }
        tx.commit()
    }

    /// Writes every key.
    pub fn save(&self, conn: &mut Connection) -> rusqlite::Result<()> {
        let tx = conn.transaction()?;
        {
            let mut upsert = tx.prepare("INSERT OR REPLACE INTO settings(key, value) VALUES (?, ?)")?;
            for (k, v) in self.rows() {
                upsert.execute(params![k, v])?;
            }
        }
        tx.commit()
    }

    /// The accent in effect as RGB, or `None` for no accent (Bone). `ui_accent` wins over
    /// Electron's `accent`; Electron's default Coral on its own isn't a choice.
    pub fn accent_rgb(&self) -> Option<[u8; 3]> {
        let chosen = self.ui_accent.as_deref();
        let hex = chosen.unwrap_or(&self.accent).trim().to_uppercase();
        if hex == "#ECECF1" || (chosen.is_none() && hex == "#E95678") {
            return None;
        }
        let h = hex.strip_prefix('#')?;
        if h.len() != 6 || !h.chars().all(|c| c.is_ascii_hexdigit()) {
            return None;
        }
        let n = u32::from_str_radix(h, 16).ok()?;
        Some([(n >> 16) as u8, (n >> 8) as u8, n as u8])
    }

    /// "oled", "dark" or "light" once "auto" follows the OS: OLED when dark, Light when light.
    pub fn resolved_theme(&self, os_is_light: bool) -> &str {
        match self.theme.as_str() {
            "dark" | "light" | "oled" => &self.theme,
            _ if os_is_light => "light",
            _ => "oled",
        }
    }

    /// The panel's background opacity: 92% when translucency is on and the theme isn't OLED.
    pub fn panel_opacity(&self, os_is_light: bool) -> f32 {
        if self.window_transparent && self.resolved_theme(os_is_light) != "oled" { 0.92 } else { 1.0 }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn table() -> Connection {
        let conn = Connection::open_in_memory().unwrap();
        conn.execute_batch("CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);").unwrap();
        conn
    }

    #[test]
    fn parse_int_matches_js_parse_int_or_fallback() {
        assert_eq!(parse_int_or("500", 1), 500);
        assert_eq!(parse_int_or("120px", 1), 120);
        assert_eq!(parse_int_or("0", 7), 7);
        assert_eq!(parse_int_or("abc", 7), 7);
        assert_eq!(parse_int_or("-5", 7), -5);
    }

    #[test]
    fn round_trips_through_the_table() {
        let mut conn = table();
        let mut s = Settings::default();
        s.theme = "oled".into();
        s.history_size = 1234;
        s.codes_mask = true;
        s.ui_accent = Some("#7C7CFF".into());
        s.ui_tip_step = 2;
        s.save(&mut conn).unwrap();
        assert_eq!(Settings::load(&conn).unwrap(), s);
    }

    #[test]
    fn save_changed_writes_only_differences() {
        let mut conn = table();
        let before = Settings::default();
        let mut after = before.clone();
        after.layout = "mosaic".into();
        after.save_changed(&before, &mut conn).unwrap();
        let n: i64 = conn.query_row("SELECT count(*) FROM settings", [], |r| r.get(0)).unwrap();
        assert_eq!(n, 1);
        assert_eq!(Settings::load(&conn).unwrap().layout, "mosaic");
    }

    #[test]
    fn accent_follows_0_5_rules() {
        let mut s = Settings::default();
        assert_eq!(s.accent_rgb(), None, "Electron's default Coral alone is no choice");
        s.ui_accent = Some("#E95678".into());
        assert_eq!(s.accent_rgb(), Some([0xE9, 0x56, 0x78]), "Coral chosen in 0.5");
        s.ui_accent = Some("#ECECF1".into());
        assert_eq!(s.accent_rgb(), None, "Bone is no accent");
        s.ui_accent = None;
        s.accent = "#5BC0BE".into();
        assert_eq!(s.accent_rgb(), Some([0x5B, 0xC0, 0xBE]), "a v0.4.2 non-default choice counts");
    }

    #[test]
    fn auto_theme_and_opacity() {
        let mut s = Settings::default();
        assert_eq!(s.resolved_theme(false), "oled");
        assert_eq!(s.resolved_theme(true), "light");
        assert_eq!(s.panel_opacity(false), 1.0, "OLED is never translucent");
        assert_eq!(s.panel_opacity(true), 0.92);
        s.theme = "dark".into();
        assert_eq!(s.panel_opacity(false), 0.92);
        s.window_transparent = false;
        assert_eq!(s.panel_opacity(false), 1.0);
    }

    #[test]
    fn tip_step_is_clamped_and_unknown_keys_ignored() {
        let conn = table();
        conn.execute_batch("INSERT INTO settings VALUES ('ui_tip_step', '9'), ('update_info', '{}');").unwrap();
        assert_eq!(Settings::load(&conn).unwrap().ui_tip_step, 3);
    }
}
