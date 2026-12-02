//! Windows' own screen snip, as GNOME's screenshot portal is for 0.5: `ms-screenclip:` opens the
//! overlay Win+Shift+S opens, and the snip lands on the clipboard. There's no answer when it's
//! cancelled, so its process is watched: gone without an image means cancelled.

use anyhow::{Context, Result};
use windows::Win32::Foundation::CloseHandle;
use windows::Win32::System::Diagnostics::ToolHelp::{CreateToolhelp32Snapshot, PROCESSENTRY32W, Process32FirstW, Process32NextW, TH32CS_SNAPPROCESS};

/// The overlay's process: Windows 10 and early 11, then Windows 11 since the Snipping Tool took it over.
const OVERLAY: &[&str] = &["screenclippinghost.exe", "snippingtool.exe"];

/// Opens the snip overlay.
pub fn start_snip() -> Result<()> {
    std::process::Command::new("explorer.exe").arg("ms-screenclip:").spawn().context("couldn't open the snip overlay")?;
    Ok(())
}

/// Whether the snip overlay is up.
pub fn snip_running() -> bool {
    unsafe {
        let Ok(snap) = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0) else { return false };
        let mut entry = PROCESSENTRY32W { dwSize: std::mem::size_of::<PROCESSENTRY32W>() as u32, ..Default::default() };
        let mut found = false;
        let mut ok = Process32FirstW(snap, &mut entry).is_ok();
        while ok {
            let len = entry.szExeFile.iter().position(|&c| c == 0).unwrap_or(entry.szExeFile.len());
            let name = String::from_utf16_lossy(&entry.szExeFile[..len]).to_lowercase();
            if OVERLAY.contains(&name.as_str()) {
                found = true;
                break;
            }
            ok = Process32NextW(snap, &mut entry).is_ok();
        }
        let _ = CloseHandle(snap);
        found
    }
}

/// The Pictures folder: Windows' known folder, else `%USERPROFILE%\Pictures`.
pub fn pictures_dir() -> std::path::PathBuf {
    use windows::Win32::UI::Shell::{FOLDERID_Pictures, KF_FLAG_DEFAULT, SHGetKnownFolderPath};
    unsafe {
        if let Ok(p) = SHGetKnownFolderPath(&FOLDERID_Pictures, KF_FLAG_DEFAULT, None) {
            let s = p.to_string().unwrap_or_default();
            windows::Win32::System::Com::CoTaskMemFree(Some(p.0 as *const _));
            if !s.is_empty() {
                return s.into();
            }
        }
    }
    std::path::PathBuf::from(std::env::var("USERPROFILE").unwrap_or_default()).join("Pictures")
}
