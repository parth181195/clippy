//! The Windows clipboard: a change listener (`AddClipboardFormatListener`, so no polling) and
//! plain reads and writes.

use std::ffi::c_void;
use std::sync::mpsc;
use std::thread;
use std::time::Duration;

use anyhow::{Context, Result, anyhow};
use windows::Win32::Foundation::{GlobalFree, HANDLE, HGLOBAL, HWND, LPARAM, LRESULT, WPARAM};
use windows::Win32::System::DataExchange::{
    AddClipboardFormatListener, CloseClipboard, EmptyClipboard, GetClipboardData, IsClipboardFormatAvailable,
    OpenClipboard, RegisterClipboardFormatW, RemoveClipboardFormatListener, SetClipboardData,
};
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::System::Memory::{GMEM_MOVEABLE, GlobalAlloc, GlobalLock, GlobalSize, GlobalUnlock};
use windows::Win32::System::Ole::{CF_DIB, CF_UNICODETEXT};
use windows::Win32::UI::WindowsAndMessaging::{
    CreateWindowExW, DefWindowProcW, DestroyWindow, DispatchMessageW, GetMessageW, HWND_MESSAGE, MSG,
    PostMessageW, RegisterClassW, WINDOW_EX_STYLE, WINDOW_STYLE, WM_CLIPBOARDUPDATE, WM_CLOSE, WNDCLASSW,
};
use windows::core::{PCWSTR, w};

use crate::{ChangeFilter, ClipboardEvent, Snapshot, WatchControl};

/// Keeps the listener thread alive; dropping it stops listening.
pub struct ClipboardWatcher {
    hwnd: isize,
    thread: Option<thread::JoinHandle<()>>,
}

impl Drop for ClipboardWatcher {
    fn drop(&mut self) {
        unsafe {
            let _ = PostMessageW(Some(HWND(self.hwnd as *mut c_void)), WM_CLOSE, WPARAM(0), LPARAM(0));
        }
        if let Some(t) = self.thread.take() {
            let _ = t.join();
        }
    }
}

unsafe extern "system" fn wndproc(hwnd: HWND, msg: u32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    unsafe { DefWindowProcW(hwnd, msg, wparam, lparam) }
}

/// Starts listening on its own thread. `on_event` runs on that thread for each change.
pub fn start_clipboard_watcher(
    control: WatchControl,
    on_event: impl Fn(ClipboardEvent) + Send + 'static,
) -> Result<ClipboardWatcher> {
    let (ready_tx, ready_rx) = mpsc::channel::<Result<isize>>();
    let thread = thread::Builder::new().name("clipboard-watcher".into()).spawn(move || {
        let hwnd = match create_listener_window() {
            Ok(h) => h,
            Err(e) => {
                let _ = ready_tx.send(Err(e));
                return;
            }
        };
        let _ = ready_tx.send(Ok(hwnd.0 as isize));
        let mut filter = ChangeFilter::default();
        // Whatever is on the clipboard at start is the baseline, not a new copy.
        let _ = filter.events(read_snapshot(), &control);
        let mut msg = MSG::default();
        unsafe {
            while GetMessageW(&mut msg, None, 0, 0).as_bool() {
                if msg.message == WM_CLIPBOARDUPDATE {
                    for ev in filter.events(read_snapshot(), &control) {
                        on_event(ev);
                    }
                } else if msg.message == WM_CLOSE {
                    break;
                }
                DispatchMessageW(&msg);
            }
            let _ = RemoveClipboardFormatListener(hwnd);
            let _ = DestroyWindow(hwnd);
        }
    })?;
    let hwnd = ready_rx.recv().context("clipboard watcher thread ended")??;
    Ok(ClipboardWatcher { hwnd, thread: Some(thread) })
}

fn create_listener_window() -> Result<HWND> {
    unsafe {
        let instance = GetModuleHandleW(None)?;
        let class = w!("ClippyClipboardListener");
        let wc = WNDCLASSW { lpfnWndProc: Some(wndproc), hInstance: instance.into(), lpszClassName: class, ..Default::default() };
        RegisterClassW(&wc); // fails harmlessly if the class already exists
        let hwnd = CreateWindowExW(
            WINDOW_EX_STYLE(0),
            class,
            w!("Clippy clipboard listener"),
            WINDOW_STYLE(0),
            0,
            0,
            0,
            0,
            Some(HWND_MESSAGE),
            None,
            Some(instance.into()),
            None,
        )?;
        AddClipboardFormatListener(hwnd)?;
        Ok(hwnd)
    }
}

/// Another program can hold the clipboard open for a moment; retry briefly.
fn open_clipboard() -> Result<()> {
    for attempt in 0..10 {
        if unsafe { OpenClipboard(None) }.is_ok() {
            return Ok(());
        }
        thread::sleep(Duration::from_millis(10 + attempt * 5));
    }
    Err(anyhow!("the clipboard is busy"))
}

struct OpenGuard;
impl Drop for OpenGuard {
    fn drop(&mut self) {
        let _ = unsafe { CloseClipboard() };
    }
}

fn registered(name: PCWSTR) -> u32 {
    unsafe { RegisterClipboardFormatW(name) }
}

fn format_bytes(format: u32) -> Option<Vec<u8>> {
    unsafe {
        let handle = GetClipboardData(format).ok()?;
        let global = HGLOBAL(handle.0);
        let ptr = GlobalLock(global);
        if ptr.is_null() {
            return None;
        }
        let size = GlobalSize(global);
        let bytes = std::slice::from_raw_parts(ptr as *const u8, size).to_vec();
        let _ = GlobalUnlock(global);
        Some(bytes)
    }
}

fn text_from_utf16(bytes: &[u8]) -> String {
    let units: Vec<u16> = bytes.chunks_exact(2).map(|c| u16::from_le_bytes([c[0], c[1]])).collect();
    let end = units.iter().position(|&u| u == 0).unwrap_or(units.len());
    String::from_utf16_lossy(&units[..end])
}

/// Windows password managers (KeePass, KeePassXC, 1Password, Bitwarden …) mark secrets with
/// these formats; they're the Windows counterpart of KDE's `x-kde-passwordManagerHint`.
fn is_sensitive() -> bool {
    unsafe {
        if IsClipboardFormatAvailable(registered(w!("ExcludeClipboardContentFromMonitorProcessing"))).is_ok()
            || IsClipboardFormatAvailable(registered(w!("Clipboard Viewer Ignore"))).is_ok()
        {
            return true;
        }
    }
    // "CanIncludeInClipboardHistory" holding a DWORD 0 means "keep out of history".
    let can_include = registered(w!("CanIncludeInClipboardHistory"));
    if unsafe { IsClipboardFormatAvailable(can_include) }.is_ok()
        && let Some(b) = format_bytes(can_include)
        && b.len() >= 4
    {
        return u32::from_le_bytes([b[0], b[1], b[2], b[3]]) == 0;
    }
    false
}

/// A device-independent bitmap from the clipboard, as PNG.
fn dib_to_png(dib: &[u8]) -> Option<Vec<u8>> {
    if dib.len() < 40 {
        return None;
    }
    // Rebuild the BMP file header the clipboard leaves out.
    let header_size = u32::from_le_bytes(dib[0..4].try_into().ok()?) as usize;
    let bit_count = u16::from_le_bytes(dib[14..16].try_into().ok()?) as usize;
    let compression = u32::from_le_bytes(dib[16..20].try_into().ok()?);
    let colors_used = u32::from_le_bytes(dib[32..36].try_into().ok()?) as usize;
    let masks = if compression == 3 && header_size == 40 { 12 } else { 0 }; // BI_BITFIELDS
    let palette_entries = match (bit_count, colors_used) {
        (b, 0) if b <= 8 => 1usize << b,
        (_, n) => n,
    };
    let palette = palette_entries * 4;
    let pixel_offset = 14 + header_size + masks + palette;
    let mut bmp = Vec::with_capacity(14 + dib.len());
    bmp.extend_from_slice(b"BM");
    bmp.extend_from_slice(&((14 + dib.len()) as u32).to_le_bytes());
    bmp.extend_from_slice(&[0, 0, 0, 0]);
    bmp.extend_from_slice(&(pixel_offset as u32).to_le_bytes());
    bmp.extend_from_slice(dib);
    let img = image::load_from_memory_with_format(&bmp, image::ImageFormat::Bmp).ok()?;
    let mut png = Vec::new();
    img.write_to(&mut std::io::Cursor::new(&mut png), image::ImageFormat::Png).ok()?;
    Some(png)
}

enum RawImage {
    Png(Vec<u8>),
    Dib(Vec<u8>),
}

fn read_snapshot() -> Snapshot {
    // Let the program that just wrote finish (delayed rendering, OLE flush) before we open the
    // clipboard; reading in the same instant can make its own clipboard call fail.
    thread::sleep(Duration::from_millis(40));
    let (text, raw_image, sensitive) = {
        if open_clipboard().is_err() {
            return Snapshot::default();
        }
        let _guard = OpenGuard;
        let sensitive = is_sensitive();
        let text = unsafe { IsClipboardFormatAvailable(CF_UNICODETEXT.0 as u32) }
            .is_ok()
            .then(|| format_bytes(CF_UNICODETEXT.0 as u32))
            .flatten();
        let raw_image = if sensitive {
            None
        } else {
            // A registered "PNG" format keeps transparency; fall back to the DIB.
            let png_format = registered(w!("PNG"));
            if unsafe { IsClipboardFormatAvailable(png_format) }.is_ok() {
                format_bytes(png_format).map(RawImage::Png)
            } else if unsafe { IsClipboardFormatAvailable(CF_DIB.0 as u32) }.is_ok() {
                format_bytes(CF_DIB.0 as u32).map(RawImage::Dib)
            } else {
                None
            }
        };
        (text, raw_image, sensitive)
        // The clipboard closes here, before any decoding.
    };
    let png = match raw_image {
        Some(RawImage::Png(p)) => Some(p),
        Some(RawImage::Dib(d)) => dib_to_png(&d),
        None => None,
    };
    Snapshot { text: text.map(|b| text_from_utf16(&b)), png, sensitive }
}

/// The clipboard's text, if it holds any.
pub fn read_text() -> Option<String> {
    open_clipboard().ok()?;
    let _guard = OpenGuard;
    unsafe { IsClipboardFormatAvailable(CF_UNICODETEXT.0 as u32) }.ok()?;
    format_bytes(CF_UNICODETEXT.0 as u32).map(|b| text_from_utf16(&b))
}

/// Replaces the clipboard with `text`.
pub fn write_text(text: &str) -> Result<()> {
    let wide: Vec<u16> = text.encode_utf16().chain(std::iter::once(0)).collect();
    open_clipboard()?;
    let _guard = OpenGuard;
    unsafe {
        EmptyClipboard()?;
        let bytes = wide.len() * 2;
        let global = GlobalAlloc(GMEM_MOVEABLE, bytes)?;
        let ptr = GlobalLock(global);
        if ptr.is_null() {
            let _ = GlobalFree(Some(global));
            return Err(anyhow!("GlobalLock failed"));
        }
        std::ptr::copy_nonoverlapping(wide.as_ptr() as *const u8, ptr as *mut u8, bytes);
        let _ = GlobalUnlock(global);
        // On success the clipboard owns the memory.
        if let Err(e) = SetClipboardData(CF_UNICODETEXT.0 as u32, Some(HANDLE(global.0))) {
            let _ = GlobalFree(Some(global));
            return Err(e.into());
        }
    }
    Ok(())
}

/// Puts `bytes` on the open clipboard under `format`; on success the clipboard owns the memory.
unsafe fn set_bytes(format: u32, bytes: &[u8]) -> Result<()> {
    unsafe {
        let global = GlobalAlloc(GMEM_MOVEABLE, bytes.len().max(1))?;
        let ptr = GlobalLock(global);
        if ptr.is_null() {
            let _ = GlobalFree(Some(global));
            return Err(anyhow!("GlobalLock failed"));
        }
        std::ptr::copy_nonoverlapping(bytes.as_ptr(), ptr as *mut u8, bytes.len());
        let _ = GlobalUnlock(global);
        if let Err(e) = SetClipboardData(format, Some(HANDLE(global.0))) {
            let _ = GlobalFree(Some(global));
            return Err(e.into());
        }
    }
    Ok(())
}

/// A 32-bit bottom-up DIB (BITMAPINFOHEADER, BI_RGB, BGRA) of a PNG, for apps that don't read
/// the PNG format.
pub fn png_to_dib(png: &[u8]) -> Option<Vec<u8>> {
    let img = image::load_from_memory(png).ok()?.to_rgba8();
    let (w, h) = img.dimensions();
    let mut out = Vec::with_capacity(40 + (w * h * 4) as usize);
    out.extend_from_slice(&40u32.to_le_bytes()); // biSize
    out.extend_from_slice(&(w as i32).to_le_bytes());
    out.extend_from_slice(&(h as i32).to_le_bytes()); // positive: bottom-up
    out.extend_from_slice(&1u16.to_le_bytes()); // planes
    out.extend_from_slice(&32u16.to_le_bytes()); // bits
    out.extend_from_slice(&0u32.to_le_bytes()); // BI_RGB
    out.extend_from_slice(&(w * h * 4).to_le_bytes());
    out.extend_from_slice(&[0u8; 16]); // resolution, palette
    for y in (0..h).rev() {
        for x in 0..w {
            let [r, g, b, a] = img.get_pixel(x, y).0;
            out.extend_from_slice(&[b, g, r, a]);
        }
    }
    Some(out)
}

/// An image's bytes as PNG: the PNG clipboard format holds only PNG, and phones send JPEG.
pub fn to_png(bytes: &[u8]) -> Option<Vec<u8>> {
    if bytes.starts_with(b"\x89PNG\r\n\x1a\n") {
        return Some(bytes.to_vec());
    }
    let img = image::load_from_memory(bytes).ok()?;
    let mut out = Vec::new();
    img.write_to(&mut std::io::Cursor::new(&mut out), image::ImageFormat::Png).ok()?;
    Some(out)
}

/// Replaces the clipboard with an image (PNG bytes, see [`to_png`]): the registered "PNG" format
/// (keeps transparency) and a DIB for everything else.
pub fn write_image(png: &[u8]) -> Result<()> {
    let dib = png_to_dib(png).context("not an image")?;
    open_clipboard()?;
    let _guard = OpenGuard;
    unsafe {
        EmptyClipboard()?;
        set_bytes(registered(w!("PNG")), png)?;
        set_bytes(CF_DIB.0 as u32, &dib)?;
    }
    Ok(())
}

/// CF_HDROP's payload: a DROPFILES header, then each path in UTF-16, NUL-ended, and a final NUL.
pub fn drop_files(paths: &[std::path::PathBuf]) -> Vec<u8> {
    let mut out = Vec::new();
    out.extend_from_slice(&20u32.to_le_bytes()); // pFiles: the header's size
    out.extend_from_slice(&[0u8; 8]); // pt
    out.extend_from_slice(&0u32.to_le_bytes()); // fNC
    out.extend_from_slice(&1u32.to_le_bytes()); // fWide
    for p in paths {
        for u in p.as_os_str().to_string_lossy().encode_utf16().chain(std::iter::once(0)) {
            out.extend_from_slice(&u.to_le_bytes());
        }
    }
    out.extend_from_slice(&[0, 0]);
    out
}

/// Replaces the clipboard with files, as Explorer's Copy does: paste puts them where it lands.
pub fn write_files(paths: &[std::path::PathBuf]) -> Result<()> {
    use windows::Win32::System::Ole::CF_HDROP;
    open_clipboard()?;
    let _guard = OpenGuard;
    unsafe {
        EmptyClipboard()?;
        set_bytes(CF_HDROP.0 as u32, &drop_files(paths))?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dib_and_drop_layouts() {
        let mut png = Vec::new();
        image::RgbaImage::from_pixel(2, 1, image::Rgba([10, 20, 30, 255]))
            .write_to(&mut std::io::Cursor::new(&mut png), image::ImageFormat::Png)
            .unwrap();
        let dib = png_to_dib(&png).unwrap();
        assert_eq!(dib.len(), 40 + 8);
        assert_eq!(&dib[40..44], &[30, 20, 10, 255], "BGRA");
        let drop = drop_files(&[std::path::PathBuf::from("C:\\a.txt")]);
        assert_eq!(&drop[..4], &20u32.to_le_bytes());
        assert_eq!(drop.len(), 20 + ("C:\\a.txt".len() + 1) * 2 + 2);
    }

    #[test]
    fn utf16_stops_at_nul() {
        let mut b: Vec<u8> = "héllo 😀".encode_utf16().flat_map(|u| u.to_le_bytes()).collect();
        b.extend_from_slice(&[0, 0, 0x41, 0]);
        assert_eq!(text_from_utf16(&b), "héllo 😀");
    }

    #[test]
    fn dib_becomes_png() {
        // 2×1 24-bit bottom-up DIB: blue, red (rows padded to 4 bytes).
        let mut dib = Vec::new();
        dib.extend_from_slice(&40u32.to_le_bytes());
        dib.extend_from_slice(&2i32.to_le_bytes());
        dib.extend_from_slice(&1i32.to_le_bytes());
        dib.extend_from_slice(&1u16.to_le_bytes());
        dib.extend_from_slice(&24u16.to_le_bytes());
        dib.extend_from_slice(&[0; 24]);
        dib.extend_from_slice(&[255, 0, 0, 0, 0, 255, 0, 0]);
        let png = dib_to_png(&dib).expect("png");
        let img = image::load_from_memory(&png).unwrap().to_rgb8();
        assert_eq!(img.get_pixel(0, 0).0, [0, 0, 255]);
        assert_eq!(img.get_pixel(1, 0).0, [255, 0, 0]);
    }
}
