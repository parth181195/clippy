//! Placing, showing and hiding the panel window by its HWND. GPUI has no per-window show, hide
//! or move, and its `activate()` re-applies the window's original placement, so the panel is
//! driven through Win32 directly (see spikes/gpui-panel/README.md).

use std::ffi::c_void;

use windows::Win32::Foundation::{HWND, POINT};
use windows::Win32::Graphics::Gdi::{GetMonitorInfoW, MONITOR_DEFAULTTONEAREST, MONITORINFO, MonitorFromPoint};
use windows::Win32::UI::HiDpi::{GetDpiForMonitor, MDT_EFFECTIVE_DPI};
use windows::Win32::UI::WindowsAndMessaging::{
    GetCursorPos, GetForegroundWindow, HWND_TOPMOST, IsWindowVisible, SW_HIDE, SWP_SHOWWINDOW, SetForegroundWindow,
    SetWindowPos, ShowWindow,
};

/// Height of the top/bottom strip and width of the left/right column, in logical pixels.
/// Same values as `panel-geometry.ts`.
pub const PANEL_STRIP_HEIGHT: f32 = 380.0;
pub const PANEL_COLUMN_WIDTH: f32 = 420.0;

fn hwnd(raw: isize) -> HWND {
    HWND(raw as *mut c_void)
}

pub fn is_window_visible(raw: isize) -> bool {
    unsafe { IsWindowVisible(hwnd(raw)).as_bool() }
}

pub fn foreground_window() -> isize {
    unsafe { GetForegroundWindow().0 as isize }
}

/// Shows the panel docked to `position` ("bottom", "top", "left", "right") of the work area of
/// the monitor under the pointer, on top and focused.
pub fn show_panel(raw: isize, position: &str) {
    let h = hwnd(raw);
    unsafe {
        let mut cursor = POINT::default();
        let _ = GetCursorPos(&mut cursor);
        let monitor = MonitorFromPoint(cursor, MONITOR_DEFAULTTONEAREST);
        let mut info = MONITORINFO { cbSize: std::mem::size_of::<MONITORINFO>() as u32, ..Default::default() };
        let _ = GetMonitorInfoW(monitor, &mut info);
        let (mut dpi_x, mut dpi_y) = (96u32, 96u32);
        let _ = GetDpiForMonitor(monitor, MDT_EFFECTIVE_DPI, &mut dpi_x, &mut dpi_y);
        let scale = dpi_y as f32 / 96.0;
        let w = info.rcWork;
        let strip = (PANEL_STRIP_HEIGHT * scale).round() as i32;
        let column = (PANEL_COLUMN_WIDTH * scale).round() as i32;
        let (x, y, cx, cy) = match position {
            "top" => (w.left, w.top, w.right - w.left, strip),
            "left" => (w.left, w.top, column, w.bottom - w.top),
            "right" => (w.right - column, w.top, column, w.bottom - w.top),
            _ => (w.left, w.bottom - strip, w.right - w.left, strip),
        };
        let _ = SetWindowPos(h, Some(HWND_TOPMOST), x, y, cx, cy, SWP_SHOWWINDOW);
        bring_to_front(h);
    }
}

/// `SetForegroundWindow`, past Windows' foreground lock: a process that didn't just receive
/// input (a tray click relayed late, a second launch, a timer) is refused. A synthetic Alt tap
/// counts as input and lifts the lock, the usual workaround; Alt alone does nothing in the app
/// that had focus.
pub(super) fn bring_to_front(h: HWND) {
    use windows::Win32::UI::Input::KeyboardAndMouse::{
        INPUT, INPUT_0, INPUT_KEYBOARD, KEYBD_EVENT_FLAGS, KEYBDINPUT, KEYEVENTF_KEYUP, SendInput, VK_MENU,
    };
    unsafe {
        if SetForegroundWindow(h).as_bool() && GetForegroundWindow() == h {
            return;
        }
        let key = |up: bool| INPUT {
            r#type: INPUT_KEYBOARD,
            Anonymous: INPUT_0 {
                ki: KEYBDINPUT { wVk: VK_MENU, dwFlags: if up { KEYEVENTF_KEYUP } else { KEYBD_EVENT_FLAGS(0) }, ..Default::default() },
            },
        };
        SendInput(&[key(false), key(true)], std::mem::size_of::<INPUT>() as i32);
        let _ = SetForegroundWindow(h);
    }
}

/// The panel is flush with the screen edge (design extract §2.4: radius 0): no Windows 11
/// rounded corners and no DWM border around it.
pub fn style_panel(raw: isize) {
    use windows::Win32::Graphics::Dwm::{
        DWMWA_BORDER_COLOR, DWMWA_COLOR_NONE, DWMWA_WINDOW_CORNER_PREFERENCE, DWMWCP_DONOTROUND, DwmSetWindowAttribute,
    };
    let h = hwnd(raw);
    unsafe {
        let corner = DWMWCP_DONOTROUND;
        let _ = DwmSetWindowAttribute(h, DWMWA_WINDOW_CORNER_PREFERENCE, &corner as *const _ as *const _, std::mem::size_of_val(&corner) as u32);
        let none = DWMWA_COLOR_NONE;
        let _ = DwmSetWindowAttribute(h, DWMWA_BORDER_COLOR, &none as *const _ as *const _, std::mem::size_of_val(&none) as u32);
    }
}

/// Lets the process `pid` take the foreground (a second launch hands its right to the first).
pub fn allow_foreground(pid: u32) {
    use windows::Win32::UI::WindowsAndMessaging::AllowSetForegroundWindow;
    unsafe {
        let _ = AllowSetForegroundWindow(pid);
    }
}

/// Hides the panel; with `restore_to`, gives focus back to that window.
pub fn hide_panel(raw: isize, restore_to: Option<isize>) {
    unsafe {
        if !IsWindowVisible(hwnd(raw)).as_bool() {
            return;
        }
        let _ = ShowWindow(hwnd(raw), SW_HIDE);
        if let Some(prev) = restore_to.filter(|&p| p != 0 && p != raw) {
            let _ = SetForegroundWindow(hwnd(prev));
        }
    }
}
