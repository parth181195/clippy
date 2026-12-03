//! Settings inside the panel: a 52 h header with Back, a 200 px section list, a hairline, then the
//! section. Port of 0.5's `settings/settings_view.dart` and its sections. ↑/↓ change the section
//! and `L` cycles the layout unless a text field has focus; Esc and Ctrl+, go back to the clips.
//! Two-factor codes and Devices join when codes and sync are ported, as 0.5 leaves them out
//! without those services.

use clippy_core::settings::{ACCENT_PRESETS, Settings};
use gpui_kit::ElementId;

use super::*;
use std::rc::Rc;

use crate::stops::{self, Press, Ring, Stop};
use crate::controls::{
    around,
    HISTORY_STEPS, LAYOUTS, OnClick, SHIFT_ONLY_HINT, accelerator_key, chord_of, group, group_digits, groups, keycap,
    layout_thumb, neighbours, row, segmented, stepper, swatch, text_input, toggle,
};
use crate::meta::bytes_text;
use crate::ui::{MONO, mono};

/// (id, title, description). The id is stored in `ui_settings_section`.
const SECTIONS: [(&str, &str, &str); 8] = [
    ("general", "General", "History and what Clippy keeps."),
    (
        "shortcuts",
        "Shortcuts",
        if cfg!(windows) { "Global shortcuts. Changes apply at once." } else { "Global shortcuts. Clippy keeps them registered with GNOME, and changes apply at once." },
    ),
    ("exclusions", "Exclusions", "Copies made while one of these apps is focused are never kept or sent to your phone."),
    (
        "codes",
        "Two-factor codes",
        if cfg!(windows) {
            "Generated on this computer from secrets only your Windows account can unlock. Never kept in history or sent to your phone."
        } else {
            "Generated on this computer from secrets in the system keyring. Never kept in history or sent to your phone."
        },
    ),
    ("layout", "Layout", "How the panel looks and where it sits."),
    ("devices", "Devices", "Phones that sync with this computer over your network, end-to-end encrypted."),
    ("actions", "Actions", "Your own commands in the right-click menu, by type."),
    ("about", "About", "Version, updates, and where your data lives."),
];

/// The shortcut rows: (action, label, optional).
const SHORTCUTS: [(&str, &str, bool); 6] = [
    ("toggle", "Open Clippy", false),
    ("paste-last", "Paste the last clip", false),
    ("toggle-incognito", "Turn incognito on or off", false),
    ("pick-color", "Pick a colour from the screen", true),
    ("codes", "Open two-factor codes", true),
    ("screenshot", "Take a screenshot", true),
];

const ACTION_TYPES: [(ContentType, &str); 6] = [
    (ContentType::Text, "Text"),
    (ContentType::Link, "Link"),
    (ContentType::Code, "Code"),
    (ContentType::Color, "Colour"),
    (ContentType::Image, "Image"),
    (ContentType::File, "File"),
];

const REPO: &str = "https://github.com/parth181195/clippy";

fn chord_mut<'a>(s: &'a mut Settings, action: &str) -> &'a mut String {
    match action {
        "toggle" => &mut s.hotkey_panel,
        "paste-last" => &mut s.hotkey_paste_last,
        "toggle-incognito" => &mut s.hotkey_incognito,
        "pick-color" => &mut s.hotkey_pick_color,
        "screenshot" => &mut s.hotkey_screenshot,
        _ => &mut s.hotkey_codes,
    }
}

fn chord(s: &Settings, action: &str) -> String {
    chord_mut(&mut s.clone(), action).clone()
}

/// v0.4.2 stored the section by its name ("Hotkeys"); 0.5 by id.
fn section_id(stored: &str) -> &'static str {
    let s = stored.to_lowercase();
    let s = if s == "hotkeys" { "shortcuts".to_string() } else { s };
    SECTIONS.iter().find(|(id, ..)| *id == s).map_or(SECTIONS[0].0, |(id, ..)| id)
}

/// "tr a-z A-Z" → ("tr", ["a-z", "A-Z"]): actions run without a shell, the clip last.
pub(super) fn split_command(line: &str) -> Option<(String, Vec<String>)> {
    let mut parts = line.split_whitespace().map(str::to_string);
    let first = parts.next()?;
    Some((first, parts.collect()))
}

/// The accent as `#RRGGBB`: Bone when there's none.
fn accent_hex(s: &Settings) -> String {
    s.accent_rgb().map_or("#ECECF1".into(), |[r, g, b]| format!("#{r:02X}{g:02X}{b:02X}"))
}

#[cfg(not(windows))]
fn detect_password_apps() -> Vec<(String, String)> {
    clippy_platform::password_apps()
}

/// Password managers installed in their usual places: (name, app id as the focused app reads).
#[cfg(windows)]
fn detect_password_apps() -> Vec<(String, String)> {
    let env = |k: &str| std::env::var(k).unwrap_or_default();
    let (pf, pf86, local) = (env("ProgramFiles"), env("ProgramFiles(x86)"), env("LOCALAPPDATA"));
    let known = [
        ("KeePassXC", "keepassxc", vec![format!("{pf}\\KeePassXC\\KeePassXC.exe")]),
        ("KeePass", "keepass", vec![format!("{pf}\\KeePass Password Safe 2\\KeePass.exe"), format!("{pf86}\\KeePass Password Safe 2\\KeePass.exe")]),
        ("1Password", "1password", vec![format!("{local}\\1Password\\app\\8\\1Password.exe"), format!("{pf}\\1Password\\app\\8\\1Password.exe")]),
        ("Bitwarden", "bitwarden", vec![format!("{local}\\Programs\\Bitwarden\\Bitwarden.exe"), format!("{pf}\\Bitwarden\\Bitwarden.exe")]),
        ("Proton Pass", "proton pass", vec![format!("{local}\\Programs\\ProtonPass\\Proton Pass.exe")]),
    ];
    known
        .into_iter()
        .filter(|(_, _, paths)| paths.iter().any(|p| std::path::Path::new(p).exists()))
        .map(|(n, id, _)| (n.to_string(), id.to_string()))
        .collect()
}

/// Settings' own state while it's open.
#[derive(Default)]
pub(super) struct SettingsUi {
    /// Clear history asks first, inline: how many it would clear.
    asking_clear: Option<i64>,
    /// The shortcut listening for its next chord, and what's held so far.
    capturing: Option<&'static str>,
    partial: String,
    /// Who else in GNOME has a chord, by action, and the chords that was asked about.
    taken: HashMap<&'static str, String>,
    #[cfg(target_os = "linux")]
    asked_about: Vec<(&'static str, String)>,
    /// About's "Shell ext", once asked; None while it's being found out.
    #[cfg(target_os = "linux")]
    shell_ext: Option<Option<String>>,
    accent: Option<Entity<InputState>>,
    bad_hex: bool,
    exclusion: Option<Entity<InputState>>,
    action_type: Option<ContentType>,
    adding_action: bool,
    action_name: Option<Entity<InputState>>,
    action_command: Option<Entity<InputState>>,
    detected: Option<Vec<(String, String)>>,
    scroll: gpui_kit::ScrollHandle,
}

impl Panel {
    pub(super) fn open_settings(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        self.overlay = None;
        self.view = View::Settings;
        stops::clear();
        self.settings_ui = SettingsUi::default();
        window.focus(&self.focus, cx);
        cx.notify();
    }

    pub(super) fn close_settings(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        self.view = View::List;
        self.settings_ui = SettingsUi::default();
        self.search.update(cx, |s, cx| s.focus(window, cx));
        cx.notify();
    }

    /// Changes settings, saves only what changed, and applies it at once: the theme, incognito's
    /// time, sensitive content, launch at login and the list. The shell re-registers changed
    /// hotkeys on its next poll.
    pub(super) fn update_settings(&mut self, f: impl FnOnce(&mut Settings), cx: &mut Context<Self>) {
        let prev = self.settings.clone();
        f(&mut self.settings);
        if self.settings == prev {
            return;
        }
        let _ = self.settings.save_changed(&prev, self.db.lock().unwrap().conn_mut());
        let s = self.settings.clone();
        if s.theme != prev.theme || s.ui_accent != prev.ui_accent || s.accent != prev.accent {
            crate::theme::apply(&s, cx);
        }
        if s.incognito_auto_disable_secs != prev.incognito_auto_disable_secs {
            self.incognito.set_auto_disable_secs(s.incognito_auto_disable_secs);
        }
        if s.skip_sensitive != prev.skip_sensitive {
            self.control.set_skip_sensitive(s.skip_sensitive);
        }
        if s.autostart != prev.autostart {
            let r = if s.autostart { clippy_platform::install_autostart(crate::profile::CHANNEL.run_value()) } else { clippy_platform::uninstall_autostart(crate::profile::CHANNEL.run_value()) };
            if let Err(e) = r {
                self.show_toast(&format!("Couldn't change launch at login: {e}"), true, cx);
            }
        }
        if s.link_previews_enabled != prev.link_previews_enabled || s.density != prev.density {
            self.refresh(cx);
        }
        // Turned on: the newest links without a preview get one.
        if s.link_previews_enabled && !prev.link_previews_enabled {
            self.backfill_previews(cx);
        }
        cx.notify();
    }

    fn set<F: Fn(&mut Settings) + 'static>(&self, f: F, cx: &mut Context<Self>) -> OnClick {
        Box::new(cx.listener(move |p, _: &ClickEvent, _, cx| p.update_settings(&f, cx)))
    }

    fn current_section(&self) -> &'static str {
        section_id(&self.settings.ui_settings_section)
    }

    fn select_section(&mut self, id: &'static str, cx: &mut Context<Self>) {
        self.settings_ui.asking_clear = None;
        self.settings_ui.capturing = None;
        if id != self.current_section() {
            // From the section list the focus stays where it is.
            if !stops::focused().is_some_and(|s| s.id.starts_with("settings-nav-")) {
                stops::clear();
            }
            self.settings_ui.scroll = gpui_kit::ScrollHandle::new();
        }
        self.update_settings(|s| s.ui_settings_section = id.to_string(), cx);
    }

    /// A settings text field has focus: keys are its own, but for Esc.
    fn settings_field_focused(&self, window: &Window, cx: &App) -> bool {
        let ui = &self.settings_ui;
        [&ui.accent, &ui.exclusion, &ui.action_name, &ui.action_command]
            .into_iter()
            .flatten()
            .any(|e| e.read(cx).focus_handle(cx).is_focused(window))
    }

    /// Keys in Settings. Always `true` (handled) unless a text field should have the key.
    pub(super) fn settings_key(&mut self, ev: &KeyDownEvent, window: &mut Window, cx: &mut Context<Self>) -> bool {
        let ks = &ev.keystroke;
        let m = ks.modifiers;
        let key = ks.key.as_str();
        if let Some(action) = self.settings_ui.capturing {
            if key == "escape" && !m.control && !m.alt && !m.shift {
                self.settings_ui.capturing = None;
            } else if let Some(name) = accelerator_key(key) {
                match chord_of(m.control, m.alt, m.shift, m.platform, &name) {
                    Some(c) => {
                        self.settings_ui.capturing = None;
                        self.update_settings(move |s| *chord_mut(s, action) = c.clone(), cx);
                    }
                    None if m.shift => self.settings_ui.partial = SHIFT_ONLY_HINT.into(),
                    None => {}
                }
            }
            cx.notify();
            return true;
        }
        if self.stop_key(ev, window, cx) {
            return true;
        }
        // Devices' own keys first: Esc leaves a rename or an Unpair question before Settings.
        if self.current_section() == "devices" && !m.control && self.devices_key(key, window, cx) {
            return true;
        }
        if key == "escape" || (key == "," && m.control) {
            if !ev.is_held {
                self.close_settings(window, cx);
            }
            return true;
        }
        if self.settings_field_focused(window, cx) || m.control || m.alt || m.platform {
            return false;
        }
        match key {
            "up" | "down" => {
                let i = SECTIONS.iter().position(|(id, ..)| *id == self.current_section()).unwrap_or(0);
                let n = SECTIONS.len();
                let next = if key == "down" { (i + 1) % n } else { (i + n - 1) % n };
                self.select_section(SECTIONS[next].0, cx);
            }
            "l" if !m.shift && !ev.is_held => {
                let docked = matches!(self.settings.panel_position.as_str(), "left" | "right");
                if !docked {
                    let i = LAYOUTS.iter().position(|(id, _)| *id == self.settings.layout).unwrap_or(0);
                    let next = LAYOUTS[(i + 1) % LAYOUTS.len()].0;
                    self.update_settings(|s| s.layout = next.into(), cx);
                }
            }
            _ => {}
        }
        true
    }

    /// Tab and Shift+Tab, before GPUI's own binding takes them (see `Panel::new`). False: not ours.
    pub(super) fn settings_tab(&mut self, back: bool, window: &mut Window, cx: &mut Context<Self>) -> bool {
        if self.view != View::Settings || self.overlay.is_some() {
            return false;
        }
        if self.settings_ui.capturing.is_some() {
            return true;
        }
        let field = stops::stops().into_iter().find(|s| s.input.as_ref().is_some_and(|i| i.read(cx).focus_handle(cx).is_focused(window)));
        // A field that isn't a stop (a phone's new name) keeps its keys.
        if field.is_none() && !self.focus.is_focused(window) {
            return false;
        }
        let from = field.map(|f| f.id).or_else(|| stops::focused().map(|s| s.id));
        match stops::advance(from.as_deref(), back) {
            Some(Stop { input: Some(i), .. }) => {
                let h = i.read(cx).focus_handle(cx);
                window.focus(&h, cx);
            }
            _ => window.focus(&self.focus, cx),
        }
        cx.notify();
        true
    }

    /// The focused control's own keys.
    fn stop_key(&mut self, ev: &KeyDownEvent, window: &mut Window, cx: &mut Context<Self>) -> bool {
        let ks = &ev.keystroke;
        let m = ks.modifiers;
        if m.control || m.alt || m.platform {
            return false;
        }
        // A text field has its own keys.
        if !self.focus.is_focused(window) {
            return false;
        }
        let Some(press) = stops::focused().and_then(|s| stops::key_press(&s, &ks.key)) else { return false };
        // One press, one action: a held Enter or Space doesn't keep pressing.
        if let Some(f) = press
            && !(ev.is_held && matches!(ks.key.as_str(), "enter" | "space"))
        {
            // After this handler: it updates the panel, which is being updated now.
            window.defer(cx, move |w, cx| f(&ClickEvent::default(), w, cx));
        }
        true
    }

    /// While a shortcut listens: what's held so far.
    pub(super) fn settings_modifiers(&mut self, m: gpui_kit::Modifiers, cx: &mut Context<Self>) -> bool {
        if self.settings_ui.capturing.is_none() {
            return false;
        }
        let held: Vec<&str> = [(m.control, "Ctrl"), (m.alt, "Alt"), (m.shift, "Shift"), (m.platform, "Super")]
            .into_iter()
            .filter_map(|(on, n)| on.then_some(n))
            .collect();
        self.settings_ui.partial = held.join(" ");
        cx.notify();
        true
    }

    /// A text field made on first use, with what Enter does.
    fn field(
        &mut self,
        slot: fn(&mut SettingsUi) -> &mut Option<Entity<InputState>>,
        value: &str,
        placeholder: &str,
        on_enter: fn(&mut Panel, &mut Window, &mut Context<Panel>),
        window: &mut Window,
        cx: &mut Context<Self>,
    ) -> Entity<InputState> {
        if let Some(e) = slot(&mut self.settings_ui) {
            return e.clone();
        }
        let (value, placeholder) = (value.to_string(), placeholder.to_string());
        let e = cx.new(|cx| {
            let mut s = InputState::new(window, cx).default_value(value);
            s.set_placeholder(placeholder, window, cx);
            s
        });
        cx.subscribe_in(&e, window, move |p: &mut Panel, _, ev: &InputEvent, w, cx| match ev {
            InputEvent::PressEnter { .. } => on_enter(p, w, cx),
            _ => cx.notify(),
        })
        .detach();
        *slot(&mut self.settings_ui) = Some(e.clone());
        e
    }

    // ── Rendering ──

    pub(super) fn render_settings(&mut self, window: &mut Window, cx: &mut Context<Self>) -> AnyElement {
        let t = theme(cx).clone();
        let current = self.current_section();
        let in_field = !self.focus.is_focused(window);
        stops::begin(in_field, self.settings_ui.scroll.clone());
        let press = |f: Press, id: String| stops::register(Stop { id, press: Some(f), ..Default::default() });
        let vertical = matches!(self.settings.panel_position.as_str(), "left" | "right");
        let (_, title, description) = *SECTIONS.iter().find(|(id, ..)| *id == current).unwrap();
        let back: Press = Rc::new(cx.listener(|p, _: &ClickEvent, w, cx| p.close_settings(w, cx)));
        let back_ring = press(back.clone(), "settings-back".into());
        let header = div()
            .h(px(52.0))
            .flex_none()
            .pl(px(12.0))
            .pr(px(20.0))
            .flex()
            .items_center()
            .border_b_1()
            .border_color(t.ink(t.hl))
            .child(stops::ringed(
                div()
                    .id("settings-back")
                    .h(px(32.0))
                    .px(px(8.0))
                    .flex()
                    .items_center()
                    .rounded(px(4.0))
                    .cursor_pointer()
                    .hover(|s| s.bg(t.ink(0.06)))
                    .on_click(move |e, w, cx| back(e, w, cx))
                    .child(sans(16.0, W4, t.fg).child("←")),
                back_ring,
                Ring::Button(4.0),
                &t,
            ))
            .child(div().w(px(8.0)))
            .child(sans(14.0, W6, t.fg).child("Settings"))
            .child(sans(12.0, W4, t.ink(t.t3)).flex_1().min_w_0().truncate().text_right().child("Esc to go back to clips"));
        let nav = div()
            .flex_none()
            .flex()
            // Docked left or right the list is across the top, one section to a line.
            .map(|d| if vertical { d.flex_col().gap(px(4.0)).px(px(12.0)).py(px(10.0)) } else { d.w(px(200.0)).flex_col().gap(px(2.0)).px(px(10.0)).py(px(12.0)) })
            .children(SECTIONS.iter().map(|&(id, title, _)| {
            let sel = id == current;
            let hover = t.ink(0.06);
            let go: Press = Rc::new(cx.listener(move |p, _: &ClickEvent, _, cx| p.select_section(id, cx)));
            let ring = press(go.clone(), format!("settings-nav-{id}"));
            let el = div()
                .id(ElementId::Name(format!("settings-nav-{id}").into()))
                .h(px(32.0))
                .px(px(12.0))
                .flex()
                .items_center()
                .rounded(px(6.0))
                .when(sel, |d| d.bg(t.stage))
                .when(!sel, |d| d.hover(move |s| s.bg(hover)))
                .cursor_pointer()
                .on_click(move |e, w, cx| go(e, w, cx))
                .child(sans(13.0, if sel { W5 } else { W4 }, if sel { t.stagefg } else { t.ink(t.t2) }).child(title));
            stops::ringed(el, ring, Ring::Button(6.0), &t)
        }));
        let body = match current {
            "general" => self.render_general(&t, cx),
            "shortcuts" => self.render_shortcuts(&t, cx),
            "exclusions" => self.render_exclusions(&t, window, cx),
            "layout" => self.render_layout(&t, window, cx),
            "actions" => self.render_actions(&t, window, cx),
            "codes" => self.render_codes_settings(&t, cx),
            "devices" => self.render_devices_settings(&t, window, cx),
            _ => self.render_about(&t, cx),
        };
        stops::end();
        let section = div()
            .id(ElementId::Name(format!("section-{current}").into()))
            .flex_1()
            .min_w_0()
            .min_h_0()
            .overflow_y_scroll()
            .track_scroll(&self.settings_ui.scroll)
            .pt(px(14.0))
            .px(px(24.0))
            .pb(px(16.0))
            .child(sans(14.0, W6, t.fg).child(title))
            .child(div().h(px(2.0)))
            .child(sans(12.0, W4, t.ink(t.t3)).child(description))
            .child(div().h(px(14.0)))
            .child(body);
        div()
            .size_full()
            .flex()
            .flex_col()
            .child(header)
            .child(div().flex_1().min_h_0().flex().when(vertical, |d| d.flex_col()).child(nav).child(div().map(|d| if vertical { d.h(px(1.0)).w_full().flex_none() } else { d.w(px(1.0)) }).bg(t.ink(t.hl))).child(section))
            .into_any_element()
    }

    fn render_general(&mut self, t: &Theme, cx: &mut Context<Self>) -> AnyElement {
        let s = self.settings.clone();
        let tog = |p: &Panel, id: &'static str, v: bool, f: fn(&mut Settings, bool), cx: &mut Context<Self>| {
            toggle(id, v, true, p.set(move |s| f(s, !v), cx), t)
        };
        let on_copy = group(
            "On copy",
            340.0,
            vec![
                row("Sound on copy", tog(self, "toggle-sound", s.sound_on_copy, |s, v| s.sound_on_copy = v, cx), None, false, t),
                row(
                    "Notifications on copy",
                    tog(self, "toggle-notifications", s.notifications_on_copy, |s, v| s.notifications_on_copy = v, cx),
                    None,
                    false,
                    t,
                ),
            ],
            t,
        );
        let links = group(
            "Links",
            340.0,
            vec![row(
                "Link previews",
                tog(self, "toggle-previews", s.link_previews_enabled, |s, v| s.link_previews_enabled = v, cx),
                Some("Fetches page titles and icons, so it contacts those sites"),
                false,
                t,
            )],
            t,
        );
        let options = [(60, "1 min"), (300, "5 min"), (900, "15 min"), (1800, "30 min"), (3600, "1 h")]
            .into_iter()
            .map(|(v, l)| (l.to_string(), s.incognito_auto_disable_secs == v, self.set(move |s| s.incognito_auto_disable_secs = v, cx)))
            .collect();
        let incognito = group(
            "Incognito",
            400.0,
            vec![row("Resumes after", segmented("incognito-secs", options, true, t), Some("Capture turns itself back on"), false, t)],
            t,
        );
        let (lower, higher) = neighbours(s.history_size, &HISTORY_STEPS);
        let step = |p: &Panel, to: Option<i64>, cx: &mut Context<Self>| to.map(|v| p.set(move |s| s.history_size = v, cx));
        let size = row(
            "History size",
            stepper("history", s.history_size, step(self, lower, cx), step(self, higher, cx), t),
            Some("Older clips roll off. Pinned and favourites stay."),
            false,
            t,
        );
        let clear = match self.settings_ui.asking_clear {
            None => row(
                "Clear history",
                text_btn(
                    "clear-history",
                    "Clear…",
                    "",
                    28.0,
                    Some(Box::new(cx.listener(|p, _: &ClickEvent, _, cx| {
                        let n = p.db.lock().unwrap().clearable_count().unwrap_or(0);
                        if n > 0 {
                            p.settings_ui.asking_clear = Some(n);
                            cx.notify();
                        }
                    }))),
                    cx,
                ),
                None,
                false,
                t,
            ),
            Some(n) => row(
                "Clear history",
                div()
                    .flex()
                    .items_center()
                    .gap(px(4.0))
                    .child(text_btn(
                        "clear-cancel",
                        "Cancel",
                        "",
                        28.0,
                        Some(Box::new(cx.listener(|p, _: &ClickEvent, _, cx| {
                            p.settings_ui.asking_clear = None;
                            cx.notify();
                        }))),
                        cx,
                    ))
                    .child(primary_btn(
                        "clear-confirm",
                        "Clear",
                        "",
                        28.0,
                        None,
                        cx.listener(|p, _: &ClickEvent, _, cx| {
                            let n = p.db.lock().unwrap().clear_history().unwrap_or(0);
                            p.settings_ui.asking_clear = None;
                            p.refresh(cx);
                            p.show_toast(&format!("Cleared {} {}", group_digits(n as i64), if n == 1 { "clip" } else { "clips" }), false, cx);
                        }),
                        cx,
                    )),
                Some(&format!("Clear {} {}? Pinned and favourites stay.", group_digits(n), if n == 1 { "clip" } else { "clips" })),
                true,
                t,
            ),
        };
        let history = group("History", 340.0, vec![size, clear], t);
        let app = group(
            "App",
            340.0,
            vec![
                row(
                    "Launch at login",
                    tog(self, "toggle-autostart", s.autostart, |s, v| s.autostart = v, cx),
                    Some(if cfg!(windows) { "Starts Clippy hidden when you sign in" } else { "Starts Clippy hidden with your session" }),
                    false,
                    t,
                ),
                row(
                    "Crash reports",
                    tog(self, "toggle-crash-reports", s.error_reporting, |s, v| s.error_reporting = v, cx),
                    Some("Error reports to Sentry, to help fix bugs. Never what you copied."),
                    false,
                    t,
                ),
            ],
            t,
        );
        let phone = self.sync.is_some().then(|| {
            group(
                "Phone",
                340.0,
                vec![
                    row(
                        "Auto-sync to phone",
                        tog(self, "toggle-sync-out", s.auto_sync_outgoing, |s, v| s.auto_sync_outgoing = v, cx),
                        Some("Text, links, code, colours and emoji up to 4 KB. Hidden clips never sync."),
                        false,
                        t,
                    ),
                    row(
                        "Accept clips from phone",
                        tog(self, "toggle-sync-in", s.auto_sync_incoming, |s, v| s.auto_sync_incoming = v, cx),
                        None,
                        false,
                        t,
                    ),
                ],
                t,
            )
        });
        groups([Some(on_copy), Some(links), phone, Some(incognito), Some(history), Some(app)].into_iter().flatten().collect()).into_any_element()
    }

    /// The installed extension and GNOME's version: GNOME's takes a moment, so it's asked aside, once.
    #[cfg(target_os = "linux")]
    fn shell_ext_text(&mut self, cx: &mut Context<Self>) -> String {
        if self.settings_ui.shell_ext.is_none() {
            self.settings_ui.shell_ext = Some(None);
            let task = cx.background_executor().spawn(async {
                let Some(version) = clippy_platform::extension::installed_version() else { return "not installed".to_string() };
                let gnome = clippy_platform::extension::gnome_version().map_or(String::new(), |g| format!(" · GNOME {g}"));
                format!("v{version}{gnome}")
            });
            cx.spawn(async move |this, cx| {
                let text = task.await;
                let _ = this.update(cx, |p, cx| {
                    p.settings_ui.shell_ext = Some(Some(text));
                    cx.notify();
                });
            })
            .detach();
        }
        self.settings_ui.shell_ext.clone().flatten().unwrap_or_else(|| "—".into())
    }

    /// Asks GNOME who else holds each chord, again whenever one changes.
    #[cfg(target_os = "linux")]
    fn look_up_chords(&mut self, cx: &mut Context<Self>) {
        let s = &self.settings;
        let chords: Vec<_> = SHORTCUTS.iter().map(|(a, ..)| (*a, chord(s, a))).collect();
        if self.settings_ui.asked_about == chords {
            return;
        }
        self.settings_ui.asked_about = chords.clone();
        let asked = chords.clone();
        let task = cx.background_executor().spawn(async move {
            chords.into_iter().filter_map(|(a, c)| Some((a, clippy_platform::shortcuts::conflict(&c)?))).collect::<HashMap<_, _>>()
        });
        cx.spawn(async move |this, cx| {
            let taken = task.await;
            let _ = this.update(cx, |p, cx| {
                if p.settings_ui.asked_about == asked {
                    p.settings_ui.taken = taken;
                    cx.notify();
                }
            });
        })
        .detach();
    }

    fn render_shortcuts(&mut self, t: &Theme, cx: &mut Context<Self>) -> AnyElement {
        let s = self.settings.clone();
        let chords: Vec<(&str, String)> = SHORTCUTS.iter().map(|(a, ..)| (*a, chord(&s, a))).collect();
        #[cfg(target_os = "linux")]
        self.look_up_chords(cx);
        let taken = self.settings_ui.taken.clone();
        let mut rows: Vec<AnyElement> = Vec::new();
        for &(action, label, optional) in SHORTCUTS.iter() {
            let c = chord(&s, action);
            let dupe = !c.is_empty() && chords.iter().any(|(a, v)| *a != action && *v == c);
            let capturing = self.settings_ui.capturing == Some(action);
            let note = if capturing {
                Some("Press the new shortcut. Esc cancels.")
            } else if dupe {
                Some("Also used by another Clippy shortcut")
            } else {
                taken.get(action).map(String::as_str)
            };
            let shown: AnyElement = if capturing {
                let partial = &self.settings_ui.partial;
                let text = if partial.is_empty() {
                    "Press keys…".to_string()
                } else if partial == SHIFT_ONLY_HINT {
                    partial.clone()
                } else {
                    format!("{partial} …")
                };
                div()
                    .flex()
                    .items_center()
                    .gap(px(6.0))
                    .child(div().size(px(6.0)).rounded_full().bg(t.ring))
                    .child(sans(12.0, W4, t.fg).child(text))
                    .into_any_element()
            } else if c.is_empty() {
                sans(12.0, W4, t.ink(t.t3)).child("Not set").into_any_element()
            } else {
                div().flex().gap(px(4.0)).children(c.split('+').map(|k| keycap(k, t))).into_any_element()
            };
            let toggle_label = if capturing { "Cancel" } else if c.is_empty() { "Set" } else { "Change" };
            let control = div()
                .h(px(28.0))
                .flex()
                .items_center()
                .child(shown)
                .child(div().w(px(8.0)))
                .child(text_btn(
                    ElementId::Name(format!("shortcut-{action}").into()),
                    toggle_label,
                    "",
                    28.0,
                    Some(Box::new(cx.listener(move |p, _: &ClickEvent, w, cx| {
                        let ui = &mut p.settings_ui;
                        ui.capturing = if ui.capturing == Some(action) { None } else { Some(action) };
                        ui.partial.clear();
                        // Keys go to the panel's own handler while it listens.
                        w.focus(&p.focus, cx);
                        cx.notify();
                    }))),
                    cx,
                ))
                .when(optional && !c.is_empty() && !capturing, |d| {
                    d.child(text_btn(
                        ElementId::Name(format!("shortcut-clear-{action}").into()),
                        "Clear",
                        "",
                        28.0,
                        Some(Box::new(cx.listener(move |p, _: &ClickEvent, _, cx| p.update_settings(|s| chord_mut(s, action).clear(), cx)))),
                        cx,
                    ))
                });
            rows.push(row(label, control, note, !capturing && note.is_some(), t));
            if cfg!(windows) && rows.len() == 3 {
                let on = s.win_v_opens;
                rows.push(row(
                    "Open with Win V",
                    toggle("toggle-win-v", on, true, self.set(move |x| x.win_v_opens = !on, cx), t),
                    Some("In place of Windows’ clipboard history, while Clippy runs"),
                    false,
                    t,
                ));
            }
        }
        let optional = rows.split_off(if cfg!(windows) { 4 } else { 3 });
        groups(vec![group("Clippy", 460.0, rows, t), group("Optional", 460.0, optional, t)]).into_any_element()
    }

    fn add_exclusion(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let Some(e) = self.settings_ui.exclusion.clone() else { return };
        let id = e.read(cx).value().trim().to_string();
        if id.is_empty() {
            return;
        }
        let _ = self.db.lock().unwrap().add_exclusion(&id);
        e.update(cx, |s, cx| s.set_value("", window, cx));
        cx.notify();
    }

    fn render_exclusions(&mut self, t: &Theme, window: &mut Window, cx: &mut Context<Self>) -> AnyElement {
        let apps = self.db.lock().unwrap().excluded_apps().unwrap_or_default();
        let detected = self.settings_ui.detected.get_or_insert_with(detect_password_apps).clone();
        let offered: Vec<_> = detected.into_iter().filter(|(_, id)| !apps.iter().any(|a| a == id)).collect();
        let input = self.field(|ui| &mut ui.exclusion, "", if cfg!(windows) { "e.g. keepassxc" } else { "e.g. org.keepassxc.KeePassXC" }, |p, w, cx| p.add_exclusion(w, cx), window, cx);
        let focused = input.read(cx).focus_handle(cx).is_focused(window);
        let chip = |label: &str| {
            div().h(px(26.0)).pl(px(10.0)).flex().items_center().rounded(px(4.0)).bg(t.ink(0.08))
                .child(mono(12.0, W4, t.fg).child(label.to_string()))
        };
        let chips = div().flex().flex_wrap().gap(px(6.0)).children(apps.iter().cloned().map(|a| {
            let id = a.clone();
            chip(&a).pr(px(4.0)).child(icon_btn(
                ElementId::Name(format!("remove-{a}").into()),
                "x",
                false,
                22.0,
                22.0,
                4.0,
                12.0,
                cx.listener(move |p, _: &ClickEvent, _, cx| {
                    let _ = p.db.lock().unwrap().remove_exclusion(&id);
                    cx.notify();
                }),
                cx,
            )
            .tooltip(tip("Remove", "")))
        }));
        let s = self.settings.clone();
        let list = group(
            &format!("{} {} excluded", apps.len(), if apps.len() == 1 { "app" } else { "apps" }),
            520.0,
            vec![
                div().h(px(4.0)).into_any_element(),
                chips.into_any_element(),
                div().h(px(8.0)).into_any_element(),
                row(
                    "Skip what password managers mark as sensitive",
                    toggle("toggle-sensitive", s.skip_sensitive, true, self.set(move |x| x.skip_sensitive = !s.skip_sensitive, cx), t),
                    None,
                    false,
                    t,
                ),
            ],
            t,
        );
        let mut add_rows = vec![
            div()
                .flex()
                .items_center()
                .gap(px(8.0))
                .child(text_input(&input, 280.0, true, focused, None, t))
                .child(primary_btn("add-app", "Add", "↵", 28.0, None, cx.listener(|p, _: &ClickEvent, w, cx| p.add_exclusion(w, cx)), cx))
                .into_any_element(),
            div().h(px(6.0)).into_any_element(),
            sans(12.0, W4, t.ink(t.t3)).child(if cfg!(windows) { "The program's name, as in its .exe, without .exe" } else { "The desktop app id, as in its .desktop file" }).into_any_element(),
        ];
        if !offered.is_empty() {
            add_rows.push(div().h(px(12.0)).into_any_element());
            add_rows.push(sans(12.0, W4, t.ink(t.t3)).child("Detected").into_any_element());
            add_rows.push(div().h(px(6.0)).into_any_element());
            add_rows.push(
                div()
                    .flex()
                    .flex_wrap()
                    .gap(px(6.0))
                    .children(offered.into_iter().map(|(name, id)| {
                        let hover = t.ink(0.12);
                        div()
                            .id(ElementId::Name(format!("detected-{id}").into()))
                            .h(px(26.0))
                            .px(px(10.0))
                            .flex()
                            .items_center()
                            .gap(px(6.0))
                            .rounded(px(4.0))
                            .bg(t.ink(0.08))
                            .cursor_pointer()
                            .hover(move |s| s.bg(hover))
                            .on_click(cx.listener(move |p, _: &ClickEvent, _, cx| {
                                let _ = p.db.lock().unwrap().add_exclusion(&id);
                                cx.notify();
                            }))
                            .child(sans(13.0, W4, t.ink(t.t2)).child("+"))
                            .child(sans(12.0, W4, t.fg).child(name))
                    }))
                    .into_any_element(),
            );
        }
        groups(vec![list, group("Add an app", 420.0, add_rows, t)]).into_any_element()
    }

    fn submit_accent(&mut self, cx: &mut Context<Self>) {
        let Some(e) = self.settings_ui.accent.clone() else { return };
        let v = e.read(cx).value().trim().to_uppercase();
        let hex = if v.starts_with('#') { v } else { format!("#{v}") };
        let ok = hex.len() == 7 && hex[1..].chars().all(|c| c.is_ascii_hexdigit());
        self.settings_ui.bad_hex = !ok;
        if ok {
            self.update_settings(move |s| s.ui_accent = Some(hex.clone()), cx);
        }
        cx.notify();
    }

    fn render_layout(&mut self, t: &Theme, window: &mut Window, cx: &mut Context<Self>) -> AnyElement {
        let s = self.settings.clone();
        let docked = matches!(s.panel_position.as_str(), "left" | "right");
        let oled = s.theme == "oled";
        let accent = accent_hex(&s);
        let thumb_acts: Vec<(bool, Press)> =
            LAYOUTS.iter().map(|&(id, _)| (s.layout == id, Rc::from(self.set(move |x| x.layout = id.into(), cx)))).collect();
        let thumbs = div()
            .id("layouts")
            .py(px(4.0))
            .flex()
            .flex_wrap()
            .gap_x(px(6.0))
            .gap_y(px(8.0))
            .children(LAYOUTS.iter().map(|&(id, label)| layout_thumb(id, label, s.layout == id, !docked, self.set(move |x| x.layout = id.into(), cx), t)));
        let thumbs = if docked {
            thumbs
        } else {
            let (prev, next) = around(&thumb_acts);
            stops::choices(thumbs, "layouts", prev, next, false, t)
        };
        let seg = |p: &Panel, id: &str, opts: &[(&'static str, &'static str)], value: &str, f: fn(&mut Settings, &str), cx: &mut Context<Self>| {
            let options = opts
                .iter()
                .map(|&(v, l)| (l.to_string(), value == v, p.set(move |s| f(s, v), cx)))
                .collect();
            segmented(id, options, true, t)
        };
        let layout = group(
            "Layout",
            460.0,
            vec![
                thumbs.into_any_element(),
                row(
                    if docked { "Docked left or right, the panel is a column" } else { "Press L to cycle them" },
                    keycap("L", t),
                    None,
                    false,
                    t,
                ),
                row(
                    "Density",
                    seg(self, "density", &[("compact", "Compact"), ("comfortable", "Comfortable"), ("spacious", "Spacious")], &s.density, |s, v| s.density = v.into(), cx),
                    None,
                    false,
                    t,
                ),
            ],
            t,
        );
        let input = self.field(|ui| &mut ui.accent, &accent, "", |p, _, cx| p.submit_accent(cx), window, cx);
        let focused = input.read(cx).focus_handle(cx).is_focused(window);
        let theme_row = row(
            "Theme",
            seg(self, "theme", &[("auto", "Auto"), ("dark", "Dark"), ("light", "Light"), ("oled", "OLED")], &s.theme, |s, v| s.theme = v.into(), cx),
            None,
            false,
            t,
        );
        let mut accents: Vec<(bool, Press)> = Vec::new();
        let swatches = div().id("accents").p(px(2.0)).flex().items_center().gap(px(8.0)).children(ACCENT_PRESETS.iter().map(|&(name, hex)| {
            let colour = crate::meta::parse_css_color(hex).unwrap_or(gpui_kit::rgb(0xECECF1));
            let h = hex.to_string();
            let choose: Press = Rc::new(cx.listener(move |p, _: &ClickEvent, w, cx| {
                    p.settings_ui.bad_hex = false;
                    let h = h.clone();
                    if let Some(e) = p.settings_ui.accent.clone() {
                        let v = h.clone();
                        e.update(cx, |s, cx| s.set_value(v, w, cx));
                    }
                    p.update_settings(move |s| s.ui_accent = Some(h.clone()), cx);
            }));
            accents.push((hex == accent, choose.clone()));
            swatch(name, colour, hex == accent, Box::new(move |e, w, cx| choose(e, w, cx)), t)
        }));
        // A custom accent counts as the first preset, as in 0.5.
        if !accents.iter().any(|a| a.0) {
            accents[0].0 = true;
        }
        let (prev, next) = around(&accents);
        let swatches = stops::choices(swatches, "accents", prev, next, false, t);
        let look = group(
            "Look",
            340.0,
            vec![
                theme_row,
                row("Accent", swatches, None, false, t),
                row(
                    "Custom accent",
                    text_input(&input, 96.0, true, focused, self.settings_ui.bad_hex.then_some("Not a colour"), t),
                    None,
                    false,
                    t,
                ),
            ],
            t,
        );
        let transparent = s.window_transparent && !oled;
        let panel = group(
            "Panel",
            340.0,
            vec![
                row(
                    "Position",
                    seg(self, "position", &[("bottom", "Bottom"), ("top", "Top"), ("left", "Left"), ("right", "Right")], &s.panel_position, |s, v| s.panel_position = v.into(), cx),
                    Some("Moves when the panel next opens"),
                    false,
                    t,
                ),
                row(
                    "Translucent",
                    toggle("toggle-translucent", transparent, !oled, self.set(move |x| x.window_transparent = !transparent, cx), t),
                    Some(if oled { "Not with OLED" } else { "Applies when Clippy next starts" }),
                    false,
                    t,
                ),
            ],
            t,
        );
        groups(vec![layout, look, panel]).into_any_element()
    }

    fn add_action(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let ui = &self.settings_ui;
        let (Some(name), Some(command)) = (ui.action_name.clone(), ui.action_command.clone()) else { return };
        let line = command.read(cx).value().to_string();
        let Some((cmd, args)) = split_command(&line) else { return };
        let label = name.read(cx).value().trim().to_string();
        let label = if label.is_empty() { line.trim().to_string() } else { label };
        let ty = ui.action_type.unwrap_or(ContentType::Link);
        let _ = self.db.lock().unwrap().add_action(ty.as_str(), &label, &cmd, &args);
        self.close_action_form(window, cx);
    }

    /// Closes the form, always empty: a cancelled form's command isn't saved by the next Add.
    fn close_action_form(&mut self, _window: &mut Window, cx: &mut Context<Self>) {
        let ui = &mut self.settings_ui;
        ui.adding_action = false;
        ui.action_name = None;
        ui.action_command = None;
        cx.notify();
    }

    fn render_actions(&mut self, t: &Theme, window: &mut Window, cx: &mut Context<Self>) -> AnyElement {
        let ty = self.settings_ui.action_type.unwrap_or(ContentType::Link);
        let type_name = ACTION_TYPES.iter().find(|(x, _)| *x == ty).map_or("Link", |(_, n)| n);
        let options = ACTION_TYPES
            .iter()
            .map(|&(x, label)| {
                let click: OnClick = Box::new(cx.listener(move |p, _: &ClickEvent, w, cx| {
                    p.settings_ui.action_type = Some(x);
                    p.close_action_form(w, cx);
                }));
                (label.to_string(), x == ty, click)
            })
            .collect();
        let actions = self.db.lock().unwrap().actions_for(ty.as_str()).unwrap_or_default();
        let mut list: Vec<AnyElement> = Vec::new();
        if actions.is_empty() {
            list.push(
                div()
                    .h(px(32.0))
                    .flex()
                    .items_center()
                    .child(sans(13.0, W4, t.ink(t.t3)).child(format!("No actions for {} clips yet.", type_name.to_lowercase())))
                    .into_any_element(),
            );
        }
        for a in actions {
            let built_in = a.is_default || a.kind == ActionKind::OpenUrl;
            let command = if a.kind == ActionKind::OpenUrl {
                if cfg!(windows) { "open <url>" } else { "xdg-open <url>" }.to_string()
            } else {
                a.command.iter().cloned().chain(a.args.iter().cloned()).chain(["<clip>".to_string()]).collect::<Vec<_>>().join(" ")
            };
            let id = a.id;
            list.push(
                div()
                    .h(px(32.0))
                    .flex()
                    .items_center()
                    .child(sans(13.0, W4, t.fg).w(px(180.0)).flex_none().truncate().child(a.label.clone()))
                    .child(mono(12.0, W4, t.ink(t.t3)).flex_1().min_w_0().truncate().child(command))
                    .child(if built_in {
                        sans(12.0, W4, t.ink(t.t3)).child("Built in").into_any_element()
                    } else {
                        icon_btn(
                            ("remove-action", id as usize),
                            "x",
                            false,
                            28.0,
                            28.0,
                            4.0,
                            14.0,
                            cx.listener(move |p, _: &ClickEvent, _, cx| {
                                let _ = p.db.lock().unwrap().remove_action(id);
                                cx.notify();
                            }),
                            cx,
                        )
                        .tooltip(tip("Remove", ""))
                        .into_any_element()
                    })
                    .into_any_element(),
            );
        }
        list.push(div().h(px(8.0)).into_any_element());
        if !self.settings_ui.adding_action {
            list.push(
                text_btn(
                    "action-add-open",
                    "Add",
                    "",
                    28.0,
                    Some(Box::new(cx.listener(|p, _: &ClickEvent, w, cx| {
                        p.settings_ui.adding_action = true;
                        cx.notify();
                        // The name field takes focus once it's made.
                        cx.defer_in(w, |p, w, cx| {
                            if let Some(e) = p.settings_ui.action_name.clone() {
                                e.update(cx, |s, cx| s.focus(w, cx));
                            }
                        });
                    }))),
                    cx,
                )
                .into_any_element(),
            );
        } else {
            let name = self.field(|ui| &mut ui.action_name, "", "Name", |p, w, cx| p.add_action(w, cx), window, cx);
            let command = self.field(|ui| &mut ui.action_command, "", "Command, e.g. code", |p, w, cx| p.add_action(w, cx), window, cx);
            let (nf, cf) = (name.read(cx).focus_handle(cx).is_focused(window), command.read(cx).focus_handle(cx).is_focused(window));
            list.push(
                div()
                    .flex()
                    .flex_wrap()
                    .items_center()
                    .gap(px(8.0))
                    .child(text_input(&name, 160.0, false, nf, None, t))
                    .child(text_input(&command, 260.0, true, cf, None, t))
                    .child(primary_btn("action-add", "Add", "↵", 28.0, None, cx.listener(|p, _: &ClickEvent, w, cx| p.add_action(w, cx)), cx))
                    .child(text_btn("action-cancel", "Cancel", "", 28.0, Some(Box::new(cx.listener(|p, _: &ClickEvent, w, cx| p.close_action_form(w, cx)))), cx))
                    .into_any_element(),
            );
            list.push(div().h(px(6.0)).into_any_element());
            list.push(sans(12.0, W4, t.ink(t.t3)).child("Runs without a shell, with the clip as the last argument.").into_any_element());
        }
        div()
            .flex()
            .flex_col()
            .child(segmented("action-type", options, true, t))
            .child(div().h(px(10.0)))
            .child(div().max_w(px(620.0)).flex().flex_col().children(list))
            .into_any_element()
    }

    fn render_about(&mut self, t: &Theme, cx: &mut Context<Self>) -> AnyElement {
        let s = self.settings.clone();
        let (count, path) = {
            let db = self.db.lock().unwrap();
            let count = db.history_count().unwrap_or(0);
            let path: Option<String> = db.conn().query_row("PRAGMA database_list", [], |r| r.get(2)).ok();
            (count, path)
        };
        // With its WAL.
        let size = |p: &str| std::fs::metadata(p).map_or(0, |m| m.len());
        let bytes = path.as_deref().map_or(0, |p| size(p) + size(&format!("{p}-wal")));
        let dir = path
            .as_deref()
            .and_then(|p| std::path::Path::new(p).parent())
            .map(|d| d.display().to_string())
            .unwrap_or_else(|| "—".into());
        #[cfg(target_os = "linux")]
        let dir = match std::env::var("HOME") {
            Ok(home) if home.len() > 1 && dir.starts_with(&home) => format!("~{}", &dir[home.len()..]),
            _ => dir,
        };
        let value = |text: String| mono(12.0, W4, t.fg).max_w(px(220.0)).truncate().child(text);
        let link = |p: &Panel, id: &'static str, text: &str, url: String, cx: &mut Context<Self>| {
            let _ = p;
            text_btn(id, text, "", 28.0, Some(Box::new(cx.listener(move |_, _: &ClickEvent, _, cx| cx.open_url(&url)))), cx)
        };
        let (status, warn, url) = super::updates::update_status(&self.updates, now_ms());
        let on_check: Option<OnClick> = (!self.updates.checking).then(|| -> OnClick { Box::new(cx.listener(|p, _: &ClickEvent, _, cx| p.check_updates(cx))) });
        let check = text_btn("about-check", "Check now", "", 28.0, on_check, cx);
        let (codes, phones) = {
            let db = self.db.lock().unwrap();
            let phones: Vec<Option<String>> = clippy_sync::store::paired_devices(&db).into_iter().map(|d| d.app_version).collect();
            (clippy_core::codes::count(&db).unwrap_or(0), phones)
        };
        let backend = if cfg!(windows) { "Windows" } else { "keyring" };
        let version = group(
            &format!("Clippy {}", env!("CARGO_PKG_VERSION")),
            360.0,
            vec![
                match url {
                    Some(url) => row("Updates", link(self, "about-newer", &status, url, cx), None, false, t),
                    None => row("Updates", check, Some(&status), warn, t),
                },
                row(
                    "Check daily",
                    toggle("toggle-check-daily", s.auto_update_check, true, self.set(move |x| x.auto_update_check = !s.auto_update_check, cx), t),
                    None,
                    false,
                    t,
                ),
            ],
            t,
        );
        let build = group(
            "Build",
            340.0,
            vec![
                row("Commit", value(option_env!("CLIPPY_COMMIT").unwrap_or("—").to_string()), None, false, t),
                row("Runtime", value("Rust · GPUI".into()), None, false, t),
                #[cfg(target_os = "linux")]
                row("Shell ext", value(self.shell_ext_text(cx)), None, false, t),
                row("Platform", value(if cfg!(windows) { format!("{} {}", std::env::consts::OS, std::env::consts::ARCH) } else { "linux".into() }), None, false, t),
            ],
            t,
        );
        let data = group(
            "Data",
            340.0,
            vec![
                row("History", value(format!("{} clips · {}", group_digits(count), bytes_text(bytes as i64))), None, false, t),
                row("Codes", value(format!("{codes} · {backend}")), None, false, t),
                row("Location", value(dir), None, false, t),
                row("Phone app", value(super::updates::phone_app_text(&phones, self.updates.last.as_ref())), None, false, t),
            ],
            t,
        );
        let links = group(
            "Links",
            340.0,
            vec![
                row("Source", link(self, "about-source", "github.com/parth181195/clippy", REPO.into(), cx), None, false, t),
                row("Changelog", link(self, "about-changelog", "Release notes", format!("{REPO}/releases"), cx), None, false, t),
                row("Issues", link(self, "about-issues", "Report a bug", format!("{REPO}/issues/new"), cx), None, false, t),
                row("License", value("GPL-3.0".into()), None, false, t),
            ],
            t,
        );
        let _ = MONO;
        groups(vec![version, build, data, links]).into_any_element()
    }
}

impl Panel {
    /// Two-factor codes: the counts, Manage / Import / Add (each comes back here on Esc), and the
    /// three switches.
    fn render_codes_settings(&mut self, t: &Theme, cx: &mut Context<Self>) -> AnyElement {
        let list = clippy_core::codes::list(&self.db.lock().unwrap()).unwrap_or_default();
        let pinned = list.iter().filter(|c| c.pinned).count();
        let available = self.cipher.as_ref().is_some_and(|c| c.available());
        let problem = self.cipher.as_ref().map_or("Codes aren’t available on this computer.".to_string(), |c| c.problem());
        let s = self.settings.clone();
        let mut summary = format!("{} {}", list.len(), if list.len() == 1 { "code" } else { "codes" });
        if pinned > 0 {
            summary.push_str(&format!(" · {pinned} pinned"));
        }
        let open = |p: &Panel, view: View, enabled: bool, cx: &mut Context<Self>| -> Option<OnClick> {
            let _ = p;
            enabled.then(|| -> OnClick { Box::new(cx.listener(move |p, _: &ClickEvent, w, cx| p.open_codes_screen(view, true, w, cx))) })
        };
        let mut yours = vec![
            sans(13.0, W4, t.fg).child(summary).into_any_element(),
            div().h(px(8.0)).into_any_element(),
            div()
                .flex()
                .flex_wrap()
                .gap(px(6.0))
                .child(text_btn("codes-manage-list", "Manage list →", "", 28.0, open(self, View::CodesManage, !list.is_empty(), cx), cx))
                .child(text_btn("codes-import-file", "Import file…", "", 28.0, open(self, View::CodesImport, available, cx), cx))
                .child(text_btn("codes-add-code", "Add code…", "", 28.0, open(self, View::CodesAdd, available, cx), cx))
                .into_any_element(),
        ];
        if !available {
            yours.push(div().h(px(6.0)).into_any_element());
            yours.push(sans(12.0, W4, t.warnt).child(problem).into_any_element());
        }
        let chord = if s.hotkey_codes.is_empty() { "not set".to_string() } else { s.hotkey_codes.replace('+', " ") };
        let copying = group(
            "Copying a code",
            420.0,
            vec![
                row(
                    "Clear the clipboard 30 s after copying a code",
                    toggle("toggle-clear-clipboard", s.codes_clear_clipboard, true, self.set(move |x| x.codes_clear_clipboard = !s.codes_clear_clipboard, cx), t),
                    None,
                    false,
                    t,
                ),
                row(
                    "Hide codes until selected",
                    toggle("toggle-mask-codes", s.codes_mask, true, self.set(move |x| x.codes_mask = !s.codes_mask, cx), t),
                    None,
                    false,
                    t,
                ),
                row("Open codes shortcut", sans(13.0, W4, t.ink(t.t2)).child(chord), Some("Set in Shortcuts."), false, t),
                row(
                    "Show the next code in the last 5 s",
                    toggle("toggle-next-code", s.codes_show_next, true, self.set(move |x| x.codes_show_next = !s.codes_show_next, cx), t),
                    None,
                    false,
                    t,
                ),
            ],
            t,
        );
        groups(vec![group("Your codes", 420.0, yours, t), copying]).into_any_element()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn commands_split_on_spaces() {
        assert_eq!(split_command("tr a-z A-Z"), Some(("tr".into(), vec!["a-z".into(), "A-Z".into()])));
        assert_eq!(split_command("   "), None);
    }

    #[test]
    fn sections_by_id() {
        assert_eq!(section_id("Hotkeys"), "shortcuts");
        assert_eq!(section_id("layout"), "layout");
        assert_eq!(section_id("codes"), "codes");
        assert_eq!(section_id("devices"), "devices");
        assert_eq!(section_id("nonsense"), "general", "an unknown section falls back");
    }
}
