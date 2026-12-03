//! Clippy's desktop app.
//!
//!   clippy                 run (its channel's profile: see `profile`)
//!   clippy --hidden        run without opening the panel (login start)
//!   clippy --report [DB]   print what a database holds and exit

#![cfg_attr(all(windows, not(debug_assertions)), windows_subsystem = "windows")]

mod assets;
mod card;
mod colour;
mod controls;
mod crash;
mod links;
mod menu;
mod meta;
mod mosaic;
mod shot;
mod shot_view;
mod oklch;
mod panel;
mod profile;
mod stage;
mod stops;
mod strip;
mod theme;
mod ui;
#[cfg(target_os = "linux")]
#[path = "shell_linux.rs"]
mod platform_shell;

use std::path::PathBuf;
use std::sync::mpsc;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use anyhow::{Context as _, Result};
use clippy_core::db::Db;
use clippy_core::pipeline::ClipboardEvent;
use clippy_core::settings::Settings;
use clippy_platform::WatchControl;
use gpui_kit::prelude::*;
use gpui_kit::{App, Bounds, WindowBackgroundAppearance, WindowBounds, WindowKind, WindowOptions, point, px, size};

use crate::panel::Panel;

/// Messages from other threads (clipboard watcher, second instance) to the UI.
enum Msg {
    Clip(ClipboardEvent, Option<String>),
    #[cfg(windows)]
    Show,
}

/// GPUI's switch for how much it thickens dark text. Ours alone: what Clippy starts doesn't get it.
pub(crate) const TEXT_CONTRAST: &str = "ZED_FONTS_GRAYSCALE_ENHANCED_CONTRAST";

fn main() -> Result<()> {
    // None, as 0.5's text: on Linux GPUI's own is a third heavier on the light themes.
    #[cfg(target_os = "linux")]
    if std::env::var_os(TEXT_CONTRAST).is_none() {
        // SAFETY: no other thread has started.
        unsafe { std::env::set_var(TEXT_CONTRAST, "0") };
    }
    let args: Vec<String> = std::env::args().skip(1).collect();
    if args.first().is_some_and(|a| a == "--report") {
        let path = args.get(1).map(PathBuf::from).or_else(profile::db_path).context("no database path")?;
        let db = Db::open(&path)?;
        let counts = db.counts()?;
        println!("{}: {} clips ({} favorites)", path.display(), counts.all, counts.favorites);
        return Ok(());
    }
    let hidden = args.iter().any(|a| a == "--hidden");
    let after = |flag: &str| args.iter().position(|a| a == flag).and_then(|i| args.get(i + 1)).map(PathBuf::from);
    let codes_probe = after("--codes-probe");
    let shot_probe = after("--shot-probe");
    let sync_probe = after("--sync-probe");
    let sync_host = after("--sync-host").and_then(|h| h.into_os_string().into_string().ok());
    let probes = Probes { codes: codes_probe, shot: shot_probe, sync: sync_probe, sync_host, upgrade: after("--upgrade-probe") };
    if probes != Probes::default() && !profile::isolated() {
        anyhow::bail!("the probes are for the isolated test session only");
    }
    run(hidden, probes)
}

/// What the tests in `desktop_flutter/tool/it` ask for (Linux): see `Panel::codes_probe`,
/// `shot_view::run_probe`, `Panel::sync_probe` and `Panel::upgrade_probe`. `sync_host`: the QR's address.
#[derive(Default, PartialEq)]
#[cfg_attr(windows, allow(dead_code))]
struct Probes {
    codes: Option<PathBuf>,
    shot: Option<PathBuf>,
    sync: Option<PathBuf>,
    sync_host: Option<String>,
    upgrade: Option<PathBuf>,
}

/// The window's HWND, or its X11 id.
pub(crate) fn hwnd_of(window: &gpui_kit::Window) -> isize {
    use raw_window_handle::{HasWindowHandle, RawWindowHandle};
    match HasWindowHandle::window_handle(window).ok().map(|h| h.as_raw()) {
        Some(RawWindowHandle::Win32(h)) => h.hwnd.get(),
        Some(RawWindowHandle::Xcb(h)) => h.window.get() as isize,
        _ => 0,
    }
}

/// GPUI's app. On Linux always on X11 (XWayland): GNOME gives a Wayland window no place, focus or
/// stacking of its own choosing. Only GPUI is told, so apps Clippy opens keep the session's.
fn application() -> gpui_kit::Application {
    let app = gpui_kit::application();
    #[cfg(target_os = "linux")]
    let app = {
        use gpui_kit::{GraphicalEnvironment, WindowingRequest};
        app.with_windowing(WindowingRequest::Windowed(GraphicalEnvironment { wayland_display: None, ..GraphicalEnvironment::detect() }))
    };
    app
}

#[cfg_attr(windows, allow(unused_variables))]
fn run(hidden: bool, probes: Probes) -> Result<()> {
    let (tx, rx) = mpsc::channel::<Msg>();

    #[cfg(windows)]
    let _instance = {
        use clippy_platform::single_instance::{Instance, acquire};
        let show_tx = tx.clone();
        match acquire(profile::CHANNEL.instance(), !hidden, move || {
            let _ = show_tx.send(Msg::Show);
        })? {
            Instance::First(guard) => guard,
            Instance::Second => return Ok(()),
        }
    };
    // The bus name is the single instance: Electron, Flutter and this never share a profile. Calls
    // that arrive before the panel is up wait in the channel.
    #[cfg(target_os = "linux")]
    let calls = {
        use clippy_platform::bus::{Claim, claim};
        let (tx, rx) = mpsc::channel();
        match claim(profile::CHANNEL.bus_name(), hidden, tx)? {
            Claim::Ours => rx,
            Claim::Taken => {
                let asked = if hidden { "" } else { "; asked it to show its panel" };
                clippy_platform::log(&format!("another Clippy owns {}{asked}", profile::CHANNEL.bus_name()));
                return Ok(());
            }
        }
    };

    let path = profile::db_path().context("no profile folder")?;
    #[cfg(windows)]
    if profile::CHANNEL != profile::Channel::Dev {
        clippy_platform::set_app_id(profile::CHANNEL.app_id());
    }
    if profile::CHANNEL == profile::Channel::Stable
        && let Some(dir) = profile::user_data()
        && let Err(e) = profile::prepare(&dir)
    {
        clippy_platform::alert(profile::CHANNEL.name(), &format!("Clippy can’t start: {e:#}."));
        return Err(e);
    }
    let db = Db::open(&path)?;
    let settings = Settings::load(db.conn())?;
    crash::install(settings.error_reporting);
    // Dev switch: one panic, off the UI thread, then exit.
    if profile::dev_var("CLIPPY_DEV_PANIC").is_some() {
        let _ = std::thread::spawn(|| panic!("a test panic, code 492817")).join();
        return Ok(());
    }
    // On by default, so a first run has it before anyone opens Settings.
    if profile::CHANNEL == profile::Channel::Stable
        && settings.autostart
        && let Err(e) = clippy_platform::install_autostart(profile::CHANNEL.run_value())
    {
        eprintln!("clippy: launch at login: {e:#}");
    }
    db.learn_thumbnail_sizes()?;
    panel::empty_files_dir();
    // 0.5's start-up backfill: thumbnails for phone images, and ≤ 320 px ones in place of
    // v0.4.2's full-size copies. On its own connection, off the UI thread.
    {
        let path = path.clone();
        std::thread::Builder::new().name("thumbnail-backfill".into()).spawn(move || {
            if let Ok(db) = Db::open(&path)
                && let Ok(ids) = db.thumbnails_to_backfill()
            {
                let done = ids.iter().filter(|&&id| db.rebuild_thumbnail(id).unwrap_or(false)).count();
                if done > 0 {
                    eprintln!("clippy: rebuilt {done} thumbnails");
                }
            }
        })?;
    }
    let db = Arc::new(Mutex::new(db));
    let control = WatchControl::new(settings.skip_sensitive);

    let _watcher = {
        let tx = tx.clone();
        clippy_platform::start_clipboard_watcher(control.clone(), move |ev| {
            let _ = tx.send(Msg::Clip(ev, clippy_platform::focused_app()));
        })?
    };
    #[cfg(target_os = "linux")]
    clippy_platform::poll_text_every(settings.polling_ms);

    application().with_assets(assets::Assets).run(move |cx: &mut App| {
        gpui_kit::init(cx);
        panel::free_keys(cx);
        if let Err(e) = assets::load_fonts(cx) {
            eprintln!("clippy: {e:#}");
        }
        theme::apply(&settings, cx);

        let options = WindowOptions {
            // On Linux the smallest there is: GPUI maps every window it makes (see style_panel).
            window_bounds: Some(WindowBounds::Windowed(if cfg!(target_os = "linux") {
                Bounds::new(point(px(0.0), px(0.0)), size(px(1.0), px(1.0)))
            } else {
                Bounds::new(point(px(0.0), px(0.0)), size(px(1200.0), px(380.0)))
            })),
            // Not `Client`: gpui-component then keeps 20 px on every side for a shadow of its own.
            // style_panel takes the frame away.
            window_decorations: cfg!(target_os = "linux").then_some(gpui_kit::WindowDecorations::Server),
            titlebar: None,
            kind: WindowKind::PopUp,
            window_background: WindowBackgroundAppearance::Transparent,
            is_movable: false,
            is_resizable: false,
            is_minimizable: false,
            focus: true,
            show: false,
            app_id: Some(profile::CHANNEL.app_id().into()),
            ..Default::default()
        };
        let db_for_panel = db.clone();
        let db_for_sync = db.clone();
        let codes_profile = path.parent().and_then(|p| p.parent()).map(|p| p.to_path_buf());
        let settings_for_panel = settings.clone();
        let control_for_panel = control.clone();
        let (window_handle, panel) = gpui_kit::open_window(options, cx, move |window, cx| {
            let hwnd = hwnd_of(window);
            clippy_platform::style_panel(hwnd);
            cx.new(|cx| {
                let mut p = Panel::new(db_for_panel, settings_for_panel, control_for_panel, window, cx);
                p.hwnd = hwnd;
                #[cfg(target_os = "linux")]
                {
                    p.shot_probe = probes.shot;
                }
                // Sync with the phones: it listens only while one is paired or a code waits.
                let mut sync = clippy_sync::service::SyncService::new(db_for_sync, env!("CARGO_PKG_VERSION"));
                sync.host_override = probes.sync_host;
                sync.start(clippy_core::model::now_ms());
                p.sync = Some(sync);
                // Electron keeps safeStorage's key in its profile's Local State, beside the folder
                // that holds clippy.db (on Linux, in the keyring).
                if let Some(user_data) = codes_profile.as_deref() {
                    p.cipher = Some(std::rc::Rc::new(clippy_platform::SafeStorage::open(user_data)));
                }
                p
            })
        })
        .expect("open the panel window");

        #[cfg(windows)]
        let mut shell = platform_shell::install(&settings);
        #[cfg(target_os = "linux")]
        let mut shell = platform_shell::install(&settings, calls);
        #[cfg(target_os = "linux")]
        clippy_platform::log("ready");
        #[cfg(target_os = "linux")]
        panel.update(cx, |p, cx| {
            if let Some(dir) = &probes.codes {
                p.codes_probe(dir, cx);
            }
            if let Some(dir) = &probes.upgrade {
                p.upgrade_probe(dir);
            }
            if let Some(dir) = probes.sync.clone() {
                p.sync_probe(dir, cx);
            }
        });

        let show = {
            let panel = panel.clone();
            move |cx: &mut App| {
                let _ = window_handle.update(cx, |_, window, cx| panel.update(cx, |p, cx| p.show(window, cx)));
            }
        };
        if !hidden {
            show(cx);
        }

        // Drain other threads' messages, hotkeys and tray clicks on the UI thread.
        cx.spawn(async move |cx| {
            loop {
                cx.background_executor().timer(Duration::from_millis(25)).await;
                let quit = cx.update(|cx| {
                    while let Ok(msg) = rx.try_recv() {
                        match msg {
                            Msg::Clip(ev, app) => panel.update(cx, |p, cx| p.on_clipboard_event(ev, app, cx)),
                            #[cfg(windows)]
                            Msg::Show => show(cx),
                        }
                    }
                    panel.update(cx, |p, cx| p.poll_sync(cx));
                    crash::set_enabled(panel.read(cx).settings.error_reporting);
                    shell.rebind(&panel.read(cx).settings);
                    for action in shell.poll() {
                        match action {
                            platform_shell::Action::TogglePanel => {
                                let _ = window_handle.update(cx, |_, window, cx| panel.update(cx, |p, cx| p.toggle(window, cx)));
                            }
                            platform_shell::Action::ShowPanel => show(cx),
                            platform_shell::Action::HidePanel => panel.update(cx, |p, cx| p.hide(true, cx)),
                            platform_shell::Action::PasteLast => panel.update(cx, |p, cx| p.paste_last(cx)),
                            platform_shell::Action::ToggleIncognito => panel.update(cx, |p, cx| p.toggle_incognito(cx)),
                            platform_shell::Action::TakeScreenshot => {
                                let _ = window_handle.update(cx, |_, window, cx| panel.update(cx, |p, cx| p.take_screenshot(false, window, cx)));
                            }
                            platform_shell::Action::PickColour => panel.update(cx, |p, cx| p.pick_from_shortcut(cx)),
                            platform_shell::Action::OpenCodes => {
                                let _ = window_handle.update(cx, |_, window, cx| panel.update(cx, |p, cx| p.show_codes(window, cx)));
                            }
                            #[cfg(target_os = "linux")]
                            platform_shell::Action::ScreenSharing(on) => panel.update(cx, |p, cx| p.set_sharing(on, cx)),
                            platform_shell::Action::Quit => return true,
                        }
                    }
                    false
                });
                if quit {
                    let _ = cx.update(|cx| cx.quit());
                    break;
                }
            }
        })
        .detach();
    });
    Ok(())
}

/// Global hotkeys and the tray icon (Windows). Electron registers the same three chords with
/// `globalShortcut` and builds the same tray menu.
#[cfg(windows)]
mod platform_shell {
    use std::str::FromStr;

    use clippy_core::settings::Settings;
    use global_hotkey::hotkey::{Code, HotKey, Modifiers};
    use global_hotkey::{GlobalHotKeyEvent, GlobalHotKeyManager, HotKeyState};
    use tray_icon::menu::{Menu, MenuEvent, MenuId, MenuItem, PredefinedMenuItem};
    use tray_icon::{Icon, TrayIcon, TrayIconBuilder, TrayIconEvent};

    pub enum Action {
        TogglePanel,
        ShowPanel,
        HidePanel,
        PasteLast,
        ToggleIncognito,
        OpenCodes,
        TakeScreenshot,
        PickColour,
        Quit,
    }

    pub struct Shell {
        manager: Option<GlobalHotKeyManager>,
        _tray: Option<TrayIcon>,
        bindings: Vec<(HotKey, Action)>,
        /// The chords last registered, to tell when Settings changed one.
        chords: [String; 6],
        /// Win+V is ours while this is here; `win_v_on` is what Settings last said.
        win_v: Option<clippy_platform::WinV>,
        win_v_on: bool,
        menu: Vec<(MenuId, Action)>,
    }

    /// "Ctrl+Alt+Shift+V" (Electron accelerator) → a hotkey.
    pub fn parse_accelerator(accel: &str) -> Option<HotKey> {
        let mut mods = Modifiers::empty();
        let mut key = None;
        for part in accel.split('+').map(str::trim).filter(|p| !p.is_empty()) {
            match part.to_ascii_lowercase().as_str() {
                "ctrl" | "control" | "cmdorctrl" | "commandorcontrol" => mods |= Modifiers::CONTROL,
                "alt" | "option" => mods |= Modifiers::ALT,
                "shift" => mods |= Modifiers::SHIFT,
                "super" | "meta" | "win" | "cmd" | "command" => mods |= Modifiers::META,
                other => {
                    let code = if other.len() == 1 && other.chars().all(|c| c.is_ascii_alphabetic()) {
                        format!("Key{}", other.to_ascii_uppercase())
                    } else if other.len() == 1 && other.chars().all(|c| c.is_ascii_digit()) {
                        format!("Digit{other}")
                    } else {
                        let mut c = other.chars();
                        c.next().map(|f| f.to_uppercase().collect::<String>() + c.as_str()).unwrap_or_default()
                    };
                    key = Code::from_str(&code).ok();
                }
            }
        }
        Some(HotKey::new(Some(mods), key?))
    }

    fn tray_icon() -> Option<Icon> {
        let img = image::load_from_memory(crate::assets::TRAY_PNG).ok()?.to_rgba8();
        let (w, h) = img.dimensions();
        Icon::from_rgba(img.into_raw(), w, h).ok()
    }

    fn chords(s: &Settings) -> [String; 6] {
        [s.hotkey_panel.clone(), s.hotkey_paste_last.clone(), s.hotkey_incognito.clone(), s.hotkey_codes.clone(), s.hotkey_screenshot.clone(), s.hotkey_pick_color.clone()]
    }

    /// Registers the three chords. Windows refuses one another app holds; that one stays unbound.
    fn register(manager: &GlobalHotKeyManager, chords: &[String; 6]) -> Vec<(HotKey, Action)> {
        let mut bindings = Vec::new();
        for (accel, action) in chords.iter().zip([Action::TogglePanel, Action::PasteLast, Action::ToggleIncognito, Action::OpenCodes, Action::TakeScreenshot, Action::PickColour]) {
            if accel.is_empty() {
                continue;
            }
            match parse_accelerator(accel) {
                Some(hk) => match manager.register(hk) {
                    Ok(()) => bindings.push((hk, action)),
                    Err(e) => eprintln!("clippy: hotkey {accel}: {e}"),
                },
                None => eprintln!("clippy: can't read hotkey {accel:?}"),
            }
        }
        bindings
    }

    pub fn install(settings: &Settings) -> Shell {
        let manager = GlobalHotKeyManager::new().ok();
        let chords = chords(settings);
        let bindings = manager.as_ref().map(|m| register(m, &chords)).unwrap_or_default();

        let show = MenuItem::new("Show panel", true, None);
        let hide = MenuItem::new("Hide panel", true, None);
        let quit = MenuItem::new("Quit Clippy", true, None);
        let menu = Menu::new();
        let _ = menu.append(&show);
        let _ = menu.append(&hide);
        let _ = menu.append(&PredefinedMenuItem::separator());
        let _ = menu.append(&quit);
        let tray = tray_icon().and_then(|icon| {
            TrayIconBuilder::new()
                .with_tooltip(crate::profile::CHANNEL.name())
                .with_icon(icon)
                .with_menu(Box::new(menu))
                .with_menu_on_left_click(false)
                .build()
                .ok()
        });
        let mut shell = Shell {
            win_v: None,
            win_v_on: false,
            manager,
            _tray: tray,
            bindings,
            chords,
            menu: vec![(show.id().clone(), Action::ShowPanel), (hide.id().clone(), Action::HidePanel), (quit.id().clone(), Action::Quit)],
        };
        shell.set_win_v(settings.win_v_opens);
        shell
    }

    impl Shell {
        fn set_win_v(&mut self, on: bool) {
            if on == self.win_v_on {
                return;
            }
            self.win_v_on = on;
            self.win_v = None;
            if on {
                match clippy_platform::WinV::start() {
                    Ok(h) => self.win_v = Some(h),
                    Err(e) => eprintln!("clippy: {e}"),
                }
            }
        }

        /// Settings changed a chord: the old ones go and the new ones register, at once.
        pub fn rebind(&mut self, settings: &Settings) {
            self.set_win_v(settings.win_v_opens);
            let chords = chords(settings);
            if chords == self.chords {
                return;
            }
            self.chords = chords;
            let Some(m) = &self.manager else { return };
            for (hk, _) in self.bindings.drain(..) {
                let _ = m.unregister(hk);
            }
            self.bindings = register(m, &self.chords);
        }

        pub fn poll(&self) -> Vec<Action> {
            let mut out = Vec::new();
            if clippy_platform::win_v_pressed() && self.win_v.is_some() {
                out.push(Action::TogglePanel);
            }
            let same = |a: &Action| -> Action {
                match a {
                    Action::TogglePanel => Action::TogglePanel,
                    Action::ShowPanel => Action::ShowPanel,
                    Action::HidePanel => Action::HidePanel,
                    Action::PasteLast => Action::PasteLast,
                    Action::ToggleIncognito => Action::ToggleIncognito,
                    Action::OpenCodes => Action::OpenCodes,
                    Action::TakeScreenshot => Action::TakeScreenshot,
                    Action::PickColour => Action::PickColour,
                    Action::Quit => Action::Quit,
                }
            };
            while let Ok(ev) = GlobalHotKeyEvent::receiver().try_recv() {
                if ev.state == HotKeyState::Pressed
                    && let Some((_, a)) = self.bindings.iter().find(|(hk, _)| hk.id() == ev.id)
                {
                    out.push(same(a));
                }
            }
            while let Ok(ev) = TrayIconEvent::receiver().try_recv() {
                if let TrayIconEvent::Click {
                    button: tray_icon::MouseButton::Left,
                    button_state: tray_icon::MouseButtonState::Up,
                    ..
                } = ev
                {
                    out.push(Action::TogglePanel);
                }
            }
            while let Ok(ev) = MenuEvent::receiver().try_recv() {
                if let Some((_, a)) = self.menu.iter().find(|(id, _)| *id == ev.id) {
                    out.push(same(a));
                }
            }
            out
        }
    }

    #[cfg(test)]
    mod tests {
        use super::*;

        #[test]
        fn accelerators() {
            let hk = parse_accelerator("Ctrl+Alt+Shift+V").unwrap();
            assert_eq!(hk, HotKey::new(Some(Modifiers::CONTROL | Modifiers::ALT | Modifiers::SHIFT), Code::KeyV));
            assert_eq!(parse_accelerator("Ctrl+Shift+I").unwrap(), HotKey::new(Some(Modifiers::CONTROL | Modifiers::SHIFT), Code::KeyI));
            assert_eq!(parse_accelerator("Ctrl+F12").unwrap(), HotKey::new(Some(Modifiers::CONTROL), Code::F12));
            assert!(parse_accelerator("").is_none());
        }
    }
}
