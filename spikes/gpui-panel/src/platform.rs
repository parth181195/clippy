//! Showing, placing and hiding the panel, and pasting into the app the user came from.
//! GPUI has no per-window show/hide/move, so on Windows this works on the HWND directly.

#[cfg(windows)]
pub use windows_impl::*;

#[cfg(not(windows))]
pub use other_impl::*;

#[cfg(windows)]
mod windows_impl {
    use std::cell::{Cell, RefCell};
    use std::ffi::c_void;
    use std::time::Duration;

    use global_hotkey::hotkey::{Code, HotKey, Modifiers};
    use global_hotkey::{GlobalHotKeyEvent, GlobalHotKeyManager, HotKeyState};
    use gpui_kit::{AnyWindowHandle, App, Window};
    use raw_window_handle::{HasWindowHandle, RawWindowHandle};
    use tray_icon::menu::{Menu, MenuEvent, MenuId, MenuItem};
    use tray_icon::{Icon, TrayIcon, TrayIconBuilder, TrayIconEvent};
    use windows::Win32::Foundation::{HWND, POINT};
    use windows::Win32::Graphics::Gdi::{
        GetMonitorInfoW, MONITOR_DEFAULTTONEAREST, MONITORINFO, MonitorFromPoint,
    };
    use windows::Win32::UI::HiDpi::{GetDpiForMonitor, MDT_EFFECTIVE_DPI};
    use windows::Win32::UI::Input::KeyboardAndMouse::{
        INPUT, INPUT_0, INPUT_KEYBOARD, KEYBD_EVENT_FLAGS, KEYBDINPUT, KEYEVENTF_KEYUP, SendInput,
        VIRTUAL_KEY, VK_CONTROL, VK_V,
    };
    use windows::Win32::UI::WindowsAndMessaging::{
        GetCursorPos, GetForegroundWindow, HWND_TOPMOST, IsWindowVisible, SW_HIDE,
        SWP_SHOWWINDOW, SetForegroundWindow, SetWindowPos, ShowWindow,
    };

    thread_local! {
        /// The app that was in front when the panel opened; focus goes back there.
        static PREVIOUS: Cell<isize> = const { Cell::new(0) };
        /// Keeps the hotkey registration and tray icon alive, plus the menu ids.
        static KEEP: RefCell<Option<(GlobalHotKeyManager, TrayIcon, MenuId, MenuId)>> =
            const { RefCell::new(None) };
    }

    fn hwnd_of(window: &Window) -> Option<HWND> {
        // GPUI's inherent `Window::window_handle` returns its own handle type; we want the raw HWND.
        match HasWindowHandle::window_handle(window).ok()?.as_raw() {
            RawWindowHandle::Win32(h) => Some(HWND(h.hwnd.get() as *mut c_void)),
            _ => None,
        }
    }

    pub fn install(_handle: AnyWindowHandle, _cx: &mut App) {
        let manager = GlobalHotKeyManager::new().expect("hotkey manager");
        let hotkey = HotKey::new(Some(Modifiers::CONTROL | Modifiers::ALT), Code::KeyV);
        if let Err(err) = manager.register(hotkey) {
            eprintln!("spike: Ctrl+Alt+V not available: {err}");
        }

        let show = MenuItem::new("Show panel   Ctrl+Alt+V", true, None);
        let quit = MenuItem::new("Quit spike", true, None);
        let menu = Menu::new();
        menu.append(&show).expect("menu");
        menu.append(&quit).expect("menu");

        // A plain violet square is enough for a spike.
        let mut rgba = Vec::with_capacity(32 * 32 * 4);
        for _ in 0..32 * 32 {
            rgba.extend_from_slice(&[0x7C, 0x5C, 0xFF, 0xFF]);
        }
        let tray = TrayIconBuilder::new()
            .with_tooltip("Clippy GPUI spike — click to toggle")
            .with_icon(Icon::from_rgba(rgba, 32, 32).expect("icon"))
            .with_menu(Box::new(menu))
            .with_menu_on_left_click(false)
            .build()
            .expect("tray icon");

        KEEP.with(|k| {
            *k.borrow_mut() = Some((manager, tray, show.id().clone(), quit.id().clone()))
        });
    }

    pub fn poll_events(handle: AnyWindowHandle, cx: &mut App) {
        let mut toggle = false;
        while let Ok(ev) = GlobalHotKeyEvent::receiver().try_recv() {
            toggle |= ev.state == HotKeyState::Pressed;
        }
        while let Ok(ev) = TrayIconEvent::receiver().try_recv() {
            if let TrayIconEvent::Click {
                button: tray_icon::MouseButton::Left,
                button_state: tray_icon::MouseButtonState::Up,
                ..
            } = ev
            {
                toggle = true;
            }
        }
        let (show_id, quit_id) =
            KEEP.with(|k| k.borrow().as_ref().map(|k| (k.2.clone(), k.3.clone()))).unzip();
        while let Ok(ev) = MenuEvent::receiver().try_recv() {
            if Some(&ev.id) == quit_id.as_ref() {
                cx.quit();
                return;
            }
            if Some(&ev.id) == show_id.as_ref() {
                toggle = true;
            }
        }
        if toggle {
            let _ = handle.update(cx, |_, window, _| {
                let Some(hwnd) = hwnd_of(window) else { return };
                if unsafe { IsWindowVisible(hwnd) }.as_bool() {
                    hide_panel(window, true);
                } else {
                    show_panel(window, hwnd);
                }
            });
        }
    }

    fn show_panel(window: &mut Window, hwnd: HWND) {
        unsafe {
            let fg = GetForegroundWindow();
            if fg != hwnd {
                PREVIOUS.with(|p| p.set(fg.0 as isize));
            }

            // Full width of the work area (above the taskbar) of the monitor the mouse is on.
            let mut cursor = POINT::default();
            let _ = GetCursorPos(&mut cursor);
            let monitor = MonitorFromPoint(cursor, MONITOR_DEFAULTTONEAREST);
            let mut info = MONITORINFO {
                cbSize: std::mem::size_of::<MONITORINFO>() as u32,
                ..Default::default()
            };
            let _ = GetMonitorInfoW(monitor, &mut info);
            let (mut dpi_x, mut dpi_y) = (96u32, 96u32);
            let _ = GetDpiForMonitor(monitor, MDT_EFFECTIVE_DPI, &mut dpi_x, &mut dpi_y);
            let work = info.rcWork;
            let height = (crate::PANEL_HEIGHT * dpi_y as f32 / 96.0).round() as i32;

            let _ = SetWindowPos(
                hwnd,
                Some(HWND_TOPMOST),
                work.left,
                work.bottom - height,
                work.right - work.left,
                height,
                SWP_SHOWWINDOW,
            );
            // Not `window.activate_window()`: GPUI's activate() re-applies its stored window
            // placement asynchronously, which moves the panel back to where it was created.
            let _ = SetForegroundWindow(hwnd);
        }
        let _ = window;
    }

    pub fn hide_panel(window: &mut Window, restore_focus: bool) {
        let Some(hwnd) = hwnd_of(window) else { return };
        unsafe {
            if !IsWindowVisible(hwnd).as_bool() {
                return;
            }
            let _ = ShowWindow(hwnd, SW_HIDE);
            if restore_focus {
                let prev = HWND(PREVIOUS.with(|p| p.get()) as *mut c_void);
                if !prev.is_invalid() {
                    let _ = SetForegroundWindow(prev);
                }
            }
        }
    }

    pub fn paste_into_previous_app(window: &mut Window, text: &str) {
        if let Err(err) = arboard::Clipboard::new().and_then(|mut c| c.set_text(text)) {
            eprintln!("spike: clipboard: {err}");
            return;
        }
        hide_panel(window, true);
        // Give the previous app a moment to take focus, then press Ctrl+V into it.
        std::thread::spawn(|| {
            std::thread::sleep(Duration::from_millis(80));
            send_ctrl_v();
        });
    }

    fn key(vk: VIRTUAL_KEY, up: bool) -> INPUT {
        INPUT {
            r#type: INPUT_KEYBOARD,
            Anonymous: INPUT_0 {
                ki: KEYBDINPUT {
                    wVk: vk,
                    dwFlags: if up { KEYEVENTF_KEYUP } else { KEYBD_EVENT_FLAGS(0) },
                    ..Default::default()
                },
            },
        }
    }

    fn send_ctrl_v() {
        let inputs = [
            key(VK_CONTROL, false),
            key(VK_V, false),
            key(VK_V, true),
            key(VK_CONTROL, true),
        ];
        unsafe {
            SendInput(&inputs, std::mem::size_of::<INPUT>() as i32);
        }
    }
}

#[cfg(not(windows))]
mod other_impl {
    use gpui_kit::{AnyWindowHandle, App, Window};

    pub fn install(_handle: AnyWindowHandle, _cx: &mut App) {}

    pub fn poll_events(_handle: AnyWindowHandle, _cx: &mut App) {}

    pub fn hide_panel(_window: &mut Window, restore_focus: bool) {
        eprintln!("spike: hide (restore focus: {restore_focus}) — not wired up on this platform yet");
    }

    pub fn paste_into_previous_app(_window: &mut Window, text: &str) {
        eprintln!("spike: would paste {text:?}");
    }
}
