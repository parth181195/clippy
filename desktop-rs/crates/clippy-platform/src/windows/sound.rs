//! The copy sound: Windows' "Asterisk" system sound, as the Electron adapter played through
//! PowerShell's `SystemSounds.Asterisk`, here without spawning a process.

use windows::Win32::System::Diagnostics::Debug::MessageBeep;
use windows::Win32::UI::WindowsAndMessaging::MB_ICONASTERISK;

pub fn play_copy_sound() {
    let _ = unsafe { MessageBeep(MB_ICONASTERISK) };
}
