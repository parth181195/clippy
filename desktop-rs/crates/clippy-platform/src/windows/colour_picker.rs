//! The screen colour picker. GNOME's portal shows a loupe for 0.5; Windows has no picker of its
//! own to call, so this is one: the desktop frozen in a window over every monitor, with a loupe
//! by the pointer. Click, Enter or Space picks; Esc, a right click or losing focus cancels; the
//! arrow keys move the pointer one pixel.

use std::cell::RefCell;
use std::ffi::c_void;
use std::sync::Once;
use std::time::Duration;

use anyhow::{Result, bail};
use windows::Win32::Foundation::{COLORREF, HWND, LPARAM, LRESULT, POINT, RECT, WPARAM};
use windows::Win32::Graphics::Gdi::*;
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::UI::HiDpi::{
    DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2, GetDpiForMonitor, MDT_EFFECTIVE_DPI, SetThreadDpiAwarenessContext,
};
use windows::Win32::UI::Input::KeyboardAndMouse::{VK_DOWN, VK_ESCAPE, VK_LEFT, VK_RETURN, VK_RIGHT, VK_SPACE, VK_UP};
use windows::Win32::UI::WindowsAndMessaging::*;
use windows::core::{PCWSTR, w};

/// Pixels across the loupe (odd: one in the middle).
const CELLS: i32 = 13;
const CLASS: PCWSTR = w!("ClippyColourPicker");

/// The loupe's sizes at one monitor's scale.
#[derive(Clone, Copy)]
struct Loupe {
    cell: i32,
    label: i32,
    gap: i32,
}

impl Loupe {
    fn at_scale(scale: f32) -> Loupe {
        let v = |x: f32| (x * scale).round() as i32;
        Loupe { cell: v(10.0).max(1), label: v(32.0), gap: v(20.0) }
    }

    fn size(&self) -> (i32, i32) {
        (self.cell * CELLS + 2, self.cell * CELLS + self.label + 2)
    }
}

/// Below and right of the pointer; on the other side where the monitor ends.
fn loupe_at(p: (i32, i32), size: (i32, i32), gap: i32, monitor: (i32, i32, i32, i32)) -> (i32, i32) {
    let (left, top, right, bottom) = monitor;
    let x = if p.0 + gap + size.0 <= right { p.0 + gap } else { p.0 - gap - size.0 };
    let y = if p.1 + gap + size.1 <= bottom { p.1 + gap } else { p.1 - gap - size.1 };
    (x.max(left), y.max(top))
}

struct Picker {
    /// The frozen desktop: its device context and pixels (0x00RRGGBB, top down).
    dc: HDC,
    bits: *const u32,
    origin: (i32, i32),
    size: (i32, i32),
    /// The pointer and the loupe drawn for it, in the window's pixels.
    at: (i32, i32),
    drawn: RECT,
    down: bool,
    picked: Option<(u8, u8, u8)>,
}

impl Picker {
    fn pixel(&self, x: i32, y: i32) -> Option<(u8, u8, u8)> {
        if x < 0 || y < 0 || x >= self.size.0 || y >= self.size.1 {
            return None;
        }
        // Inside the DIB section: bounds checked above.
        let v = unsafe { *self.bits.add((y * self.size.0 + x) as usize) };
        Some(((v >> 16) as u8, (v >> 8) as u8, v as u8))
    }

    /// The loupe's box for the pointer, in the window's pixels, and its sizes.
    fn loupe(&self) -> (RECT, Loupe) {
        let screen = POINT { x: self.at.0 + self.origin.0, y: self.at.1 + self.origin.1 };
        let mut info = MONITORINFO { cbSize: size_of::<MONITORINFO>() as u32, ..Default::default() };
        let (mut dx, mut dy) = (96u32, 96u32);
        unsafe {
            let m = MonitorFromPoint(screen, MONITOR_DEFAULTTONEAREST);
            let _ = GetMonitorInfoW(m, &mut info);
            let _ = GetDpiForMonitor(m, MDT_EFFECTIVE_DPI, &mut dx, &mut dy);
        }
        let l = Loupe::at_scale(dy as f32 / 96.0);
        let r = info.rcMonitor;
        let m = (r.left - self.origin.0, r.top - self.origin.1, r.right - self.origin.0, r.bottom - self.origin.1);
        let (w, h) = l.size();
        let (x, y) = loupe_at(self.at, (w, h), l.gap, m);
        (RECT { left: x, top: y, right: x + w, bottom: y + h }, l)
    }
}

thread_local! {
    static PICKER: RefCell<Option<Picker>> = const { RefCell::new(None) };
}

fn rgb(r: u8, g: u8, b: u8) -> COLORREF {
    COLORREF(r as u32 | (g as u32) << 8 | (b as u32) << 16)
}

unsafe fn fill(dc: HDC, rect: RECT, c: COLORREF) {
    unsafe {
        let brush = CreateSolidBrush(c);
        FillRect(dc, &rect, brush);
        let _ = DeleteObject(brush.into());
    }
}

unsafe fn draw_loupe(dc: HDC, p: &Picker) {
    unsafe {
        let (r, l) = p.loupe();
        fill(dc, r, rgb(0x3A, 0x3A, 0x40));
        let (gx, gy) = (r.left + 1, r.top + 1);
        for row in 0..CELLS {
            for col in 0..CELLS {
                let (cr, cg, cb) = p.pixel(p.at.0 + col - CELLS / 2, p.at.1 + row - CELLS / 2).unwrap_or((0, 0, 0));
                let (x, y) = (gx + col * l.cell, gy + row * l.cell);
                fill(dc, RECT { left: x, top: y, right: x + l.cell, bottom: y + l.cell }, rgb(cr, cg, cb));
            }
        }
        // The middle pixel: black inside white, seen on any colour.
        let (x, y) = (gx + CELLS / 2 * l.cell, gy + CELLS / 2 * l.cell);
        let mid = |d: i32| RECT { left: x - d, top: y - d, right: x + l.cell + d, bottom: y + l.cell + d };
        for (d, c) in [(2, rgb(255, 255, 255)), (1, rgb(0, 0, 0))] {
            let brush = CreateSolidBrush(c);
            FrameRect(dc, &mid(d), brush);
            let _ = DeleteObject(brush.into());
        }
        // The swatch and its hex.
        let (cr, cg, cb) = p.pixel(p.at.0, p.at.1).unwrap_or((0, 0, 0));
        let top = gy + CELLS * l.cell;
        let mut label = RECT { left: gx, top, right: r.right - 1, bottom: r.bottom - 1 };
        fill(dc, label, rgb(0x16, 0x16, 0x18));
        let pad = l.label / 4;
        // Outlined, so a dark colour's swatch shows too.
        let swatch = |d: i32| RECT { left: gx + pad - d, top: top + pad - d, right: gx + l.label - pad + d, bottom: top + l.label - pad + d };
        fill(dc, swatch(1), rgb(0x6A, 0x6A, 0x72));
        fill(dc, swatch(0), rgb(cr, cg, cb));
        let font = CreateFontW(
            -(l.label * 13 / 32), 0, 0, 0, 500, 0, 0, 0,
            DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY, 0, w!("Consolas"),
        );
        let old = SelectObject(dc, font.into());
        SetBkMode(dc, TRANSPARENT);
        SetTextColor(dc, rgb(0xEC, 0xEC, 0xF1));
        label.left = gx + l.label;
        let mut text: Vec<u16> = format!("#{cr:02X}{cg:02X}{cb:02X}").encode_utf16().collect();
        DrawTextW(dc, &mut text, &mut label, DT_LEFT | DT_VCENTER | DT_SINGLELINE);
        SelectObject(dc, old);
        let _ = DeleteObject(font.into());
    }
}

unsafe fn paint(h: HWND, p: &mut Picker) {
    unsafe {
        let mut ps = PAINTSTRUCT::default();
        let dc = BeginPaint(h, &mut ps);
        let r = ps.rcPaint;
        let (w, ht) = (r.right - r.left, r.bottom - r.top);
        if w > 0 && ht > 0 {
            // Drawn off screen first, so the loupe doesn't flicker.
            let mem = CreateCompatibleDC(Some(dc));
            let bmp = CreateCompatibleBitmap(dc, w, ht);
            let old = SelectObject(mem, bmp.into());
            let _ = SetViewportOrgEx(mem, -r.left, -r.top, None);
            let _ = BitBlt(mem, r.left, r.top, w, ht, Some(p.dc), r.left, r.top, SRCCOPY);
            draw_loupe(mem, p);
            let _ = BitBlt(dc, r.left, r.top, w, ht, Some(mem), r.left, r.top, SRCCOPY);
            SelectObject(mem, old);
            let _ = DeleteObject(bmp.into());
            let _ = DeleteDC(mem);
        }
        p.drawn = p.loupe().0;
        let _ = EndPaint(h, &ps);
    }
}

fn close(h: HWND) {
    unsafe {
        let _ = PostMessageW(Some(h), WM_CLOSE, WPARAM(0), LPARAM(0));
    }
}

/// With the picker, unless it's borrowed already: a Win32 call can send messages back in.
fn with<R>(f: impl FnOnce(&mut Picker) -> R) -> Option<R> {
    PICKER.with(|c| c.try_borrow_mut().ok().and_then(|mut p| p.as_mut().map(f)))
}

unsafe extern "system" fn proc(h: HWND, msg: u32, wp: WPARAM, lp: LPARAM) -> LRESULT {
    let point = || ((lp.0 & 0xFFFF) as i16 as i32, ((lp.0 >> 16) & 0xFFFF) as i16 as i32);
    let pick = || {
        with(|p| p.picked = p.pixel(p.at.0, p.at.1));
        close(h);
    };
    unsafe {
        match msg {
            WM_ERASEBKGND => return LRESULT(1),
            WM_PAINT => {
                if with(|p| paint(h, p)).is_none() {
                    let _ = ValidateRect(Some(h), None);
                }
            }
            WM_MOUSEMOVE => {
                let rects = with(|p| {
                    p.at = point();
                    (p.drawn, p.loupe().0)
                });
                if let Some((old, new)) = rects {
                    let _ = InvalidateRect(Some(h), Some(&old), false);
                    let _ = InvalidateRect(Some(h), Some(&new), false);
                }
            }
            WM_LBUTTONDOWN => {
                with(|p| p.down = true);
            }
            // On release, so the click doesn't end in whatever is underneath.
            WM_LBUTTONUP => {
                let ours = with(|p| {
                    p.at = point();
                    p.down
                });
                if ours == Some(true) {
                    pick();
                }
            }
            WM_RBUTTONUP => close(h),
            WM_KEYDOWN => {
                let key = wp.0 as u16;
                let nudge = |dx: i32, dy: i32| {
                    let mut c = POINT::default();
                    let _ = GetCursorPos(&mut c);
                    let _ = SetCursorPos(c.x + dx, c.y + dy);
                };
                match key {
                    k if k == VK_ESCAPE.0 => close(h),
                    k if k == VK_RETURN.0 || k == VK_SPACE.0 => pick(),
                    k if k == VK_LEFT.0 => nudge(-1, 0),
                    k if k == VK_RIGHT.0 => nudge(1, 0),
                    k if k == VK_UP.0 => nudge(0, -1),
                    k if k == VK_DOWN.0 => nudge(0, 1),
                    _ => {}
                }
            }
            // Alt+Tab, a notification taking focus, or the time limit.
            WM_ACTIVATE if (wp.0 & 0xFFFF) as u32 == WA_INACTIVE => close(h),
            WM_TIMER => close(h),
            // Alt alone would start Windows' menu loop and hold the keys.
            WM_SYSCOMMAND if (wp.0 & 0xFFF0) as u32 == SC_KEYMENU => {}
            WM_DESTROY => PostQuitMessage(0),
            _ => return DefWindowProcW(h, msg, wp, lp),
        }
    }
    LRESULT(0)
}

/// Shows the picker and waits for a colour; None when cancelled or after `timeout`. Blocks:
/// call it off the UI thread.
pub fn pick_colour(timeout: Duration) -> Result<Option<(u8, u8, u8)>> {
    // A thread of its own: its message loop and DPI setting are nobody else's.
    std::thread::spawn(move || unsafe { run(timeout) }).join().unwrap_or_else(|_| bail!("the colour picker stopped"))
}

unsafe fn run(timeout: Duration) -> Result<Option<(u8, u8, u8)>> {
    unsafe {
        // Real pixels on every monitor.
        SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
        let instance = GetModuleHandleW(None)?.into();
        static REGISTER: Once = Once::new();
        REGISTER.call_once(|| {
            let class = WNDCLASSW {
                lpfnWndProc: Some(proc),
                hInstance: instance,
                hCursor: LoadCursorW(None, IDC_CROSS).unwrap_or_default(),
                lpszClassName: CLASS,
                ..Default::default()
            };
            RegisterClassW(&class);
        });

        let (x, y) = (GetSystemMetrics(SM_XVIRTUALSCREEN), GetSystemMetrics(SM_YVIRTUALSCREEN));
        let (w, h) = (GetSystemMetrics(SM_CXVIRTUALSCREEN), GetSystemMetrics(SM_CYVIRTUALSCREEN));
        let screen = GetDC(None);
        let dc = CreateCompatibleDC(Some(screen));
        let info = BITMAPINFO {
            bmiHeader: BITMAPINFOHEADER {
                biSize: size_of::<BITMAPINFOHEADER>() as u32,
                biWidth: w,
                biHeight: -h,
                biPlanes: 1,
                biBitCount: 32,
                ..Default::default()
            },
            ..Default::default()
        };
        let mut bits: *mut c_void = std::ptr::null_mut();
        let bitmap = CreateDIBSection(Some(screen), &info, DIB_RGB_COLORS, &mut bits, None, 0);
        let bitmap = match bitmap {
            Ok(b) if !bits.is_null() => b,
            _ => {
                let _ = DeleteDC(dc);
                ReleaseDC(None, screen);
                bail!("couldn't read the screen");
            }
        };
        let old = SelectObject(dc, bitmap.into());
        let grabbed = BitBlt(dc, 0, 0, w, h, Some(screen), x, y, SRCCOPY | CAPTUREBLT);
        let _ = GdiFlush();
        ReleaseDC(None, screen);

        let result = grabbed.map_err(anyhow::Error::from).and_then(|_| {
            let mut c = POINT::default();
            let _ = GetCursorPos(&mut c);
            PICKER.set(Some(Picker {
                dc,
                bits: bits as *const u32,
                origin: (x, y),
                size: (w, h),
                at: (c.x - x, c.y - y),
                drawn: RECT::default(),
                down: false,
                picked: None,
            }));
            let hwnd = CreateWindowExW(
                WS_EX_TOPMOST | WS_EX_TOOLWINDOW,
                CLASS,
                w!("Pick a colour"),
                WS_POPUP,
                x, y, w, h,
                None, None, Some(instance), None,
            )?;
            SetTimer(Some(hwnd), 1, timeout.as_millis() as u32, None);
            let _ = ShowWindow(hwnd, SW_SHOW);
            super::window::bring_to_front(hwnd);
            let mut msg = MSG::default();
            while GetMessageW(&mut msg, None, 0, 0).0 > 0 {
                DispatchMessageW(&msg);
            }
            Ok(())
        });
        let picked = PICKER.take().and_then(|p| p.picked);
        SelectObject(dc, old);
        let _ = DeleteObject(bitmap.into());
        let _ = DeleteDC(dc);
        result.map(|_| picked)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_loupe_stays_on_its_monitor() {
        let l = Loupe::at_scale(1.0);
        let (size, m) = (l.size(), (0, 0, 1920, 1080));
        assert_eq!(size, (132, 164));
        assert_eq!(loupe_at((100, 100), size, l.gap, m), (120, 120));
        assert_eq!(loupe_at((1900, 100), size, l.gap, m), (1900 - 20 - 132, 120));
        assert_eq!(loupe_at((100, 1070), size, l.gap, m), (120, 1070 - 20 - 164));
        // A second monitor to the left, at negative coordinates.
        assert_eq!(loupe_at((-1915, 10), size, l.gap, (-1920, 0, 0, 1080)), (-1895, 30));
    }

    #[test]
    fn pixels_read_as_rgb_and_outside_is_none() {
        let px = [0x00E95678u32, 0x00000001];
        let p = Picker {
            dc: HDC::default(), bits: px.as_ptr(), origin: (0, 0), size: (2, 1), at: (0, 0), drawn: RECT::default(), down: false, picked: None,
        };
        assert_eq!(p.pixel(0, 0), Some((0xE9, 0x56, 0x78)));
        assert_eq!(p.pixel(1, 0), Some((0, 0, 1)));
        assert_eq!(p.pixel(2, 0), None);
        assert_eq!(p.pixel(0, -1), None);
    }
}
