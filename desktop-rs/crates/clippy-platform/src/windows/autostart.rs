//! Launch at login: the per-user `Run` key, with `--hidden` so Clippy starts in the tray.

use anyhow::Result;
use windows::Win32::System::Registry::{
    HKEY, HKEY_CURRENT_USER, KEY_SET_VALUE, REG_SZ, RegCloseKey, RegDeleteValueW, RegOpenKeyExW, RegSetValueExW,
};
use windows::core::{HSTRING, w};

/// Electron's: the stable app takes its place.
const ELECTRON: windows::core::PCWSTR = w!("electron.app.Clippy");

fn run_key() -> Result<HKEY> {
    let mut key = HKEY::default();
    unsafe {
        RegOpenKeyExW(HKEY_CURRENT_USER, w!(r"Software\Microsoft\Windows\CurrentVersion\Run"), Some(0), KEY_SET_VALUE, &mut key)
            .ok()?;
    }
    Ok(key)
}

/// `value` names the entry: one for each channel.
pub fn install_autostart(value: &str) -> Result<()> {
    let exe = std::env::current_exe()?;
    let command = format!("\"{}\" --hidden", exe.display());
    let wide: Vec<u16> = command.encode_utf16().chain(std::iter::once(0)).collect();
    let bytes = unsafe { std::slice::from_raw_parts(wide.as_ptr() as *const u8, wide.len() * 2) };
    let key = run_key()?;
    let result = unsafe { RegSetValueExW(key, &HSTRING::from(value), Some(0), REG_SZ, Some(bytes)) };
    unsafe {
        if result.is_ok() && value == "Clippy" {
            let _ = RegDeleteValueW(key, ELECTRON);
        }
        let _ = RegCloseKey(key);
    }
    result.ok()?;
    Ok(())
}

pub fn uninstall_autostart(value: &str) -> Result<()> {
    let key = run_key()?;
    unsafe {
        let _ = RegDeleteValueW(key, &HSTRING::from(value));
        if value == "Clippy" {
            let _ = RegDeleteValueW(key, ELECTRON);
        }
        let _ = RegCloseKey(key);
    }
    Ok(())
}
