//! Launch at login: the per-user `Run` key, with `--hidden` so Clippy starts in the tray.

use anyhow::Result;
use windows::Win32::System::Registry::{
    HKEY, HKEY_CURRENT_USER, KEY_SET_VALUE, REG_SZ, RegCloseKey, RegDeleteValueW, RegOpenKeyExW, RegSetValueExW,
};
use windows::core::{HSTRING, w};

const VALUE: windows::core::PCWSTR = w!("Clippy");

fn run_key() -> Result<HKEY> {
    let mut key = HKEY::default();
    unsafe {
        RegOpenKeyExW(HKEY_CURRENT_USER, w!(r"Software\Microsoft\Windows\CurrentVersion\Run"), Some(0), KEY_SET_VALUE, &mut key)
            .ok()?;
    }
    Ok(key)
}

pub fn install_autostart() -> Result<()> {
    let exe = std::env::current_exe()?;
    let command = format!("\"{}\" --hidden", exe.display());
    let wide: Vec<u16> = command.encode_utf16().chain(std::iter::once(0)).collect();
    let bytes = unsafe { std::slice::from_raw_parts(wide.as_ptr() as *const u8, wide.len() * 2) };
    let key = run_key()?;
    let result = unsafe { RegSetValueExW(key, VALUE, Some(0), REG_SZ, Some(bytes)) };
    unsafe {
        let _ = RegCloseKey(key);
    }
    result.ok()?;
    Ok(())
}

pub fn uninstall_autostart() -> Result<()> {
    let key = run_key()?;
    unsafe {
        let _ = RegDeleteValueW(key, VALUE);
        let _ = RegCloseKey(key);
    }
    Ok(())
}

#[allow(dead_code)]
fn _unused(_: HSTRING) {}
