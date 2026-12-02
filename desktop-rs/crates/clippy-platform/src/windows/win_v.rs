//! Win+V opens Clippy, when asked for. The shell holds Win+V, so RegisterHotKey can't have it; a
//! low-level keyboard hook takes it while Clippy runs and changes nothing in Windows. The hook
//! looks at V with Win held, lets every other key through and keeps nothing.
//!
//! Keys for a window running as administrator don't reach it: there Windows' own panel opens.

use std::cell::Cell;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc;
use std::thread::JoinHandle;

use anyhow::{Result, bail};
use windows::Win32::Foundation::{LPARAM, LRESULT, WPARAM};
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::System::Threading::GetCurrentThreadId;
use windows::Win32::UI::Input::KeyboardAndMouse::{
    GetAsyncKeyState, INPUT, INPUT_0, INPUT_KEYBOARD, KEYBD_EVENT_FLAGS, KEYBDINPUT, KEYEVENTF_KEYUP, SendInput, VIRTUAL_KEY, VK_CONTROL,
    VK_LWIN, VK_MENU, VK_RWIN, VK_SHIFT, VK_V,
};
use windows::Win32::UI::WindowsAndMessaging::{
    CallNextHookEx, GetMessageW, HC_ACTION, KBDLLHOOKSTRUCT, MSG, PostThreadMessageW, SetWindowsHookExW, UnhookWindowsHookEx, WH_KEYBOARD_LL,
    WM_KEYDOWN, WM_QUIT, WM_SYSKEYDOWN,
};

/// An unassigned key, tapped so Windows sees Win used in a combination: letting go of Win alone
/// would open Start.
const NO_KEY: VIRTUAL_KEY = VIRTUAL_KEY(0xE8);

#[derive(Debug, PartialEq)]
enum Step {
    Pass,
    /// Ours: Windows doesn't see it.
    Swallow,
    /// Ours, and Clippy opens.
    Fire,
}

/// What to do with V going down or up. `taken`: our V is held. `win` and `other`: Win, and
/// any of Ctrl, Alt and Shift, are held.
fn step(taken: &mut bool, down: bool, win: bool, other: bool) -> Step {
    if !down {
        return if std::mem::take(taken) { Step::Swallow } else { Step::Pass };
    }
    if *taken {
        return Step::Swallow; // it repeats while held
    }
    if win && !other {
        *taken = true;
        return Step::Fire;
    }
    Step::Pass
}

static PRESSED: AtomicBool = AtomicBool::new(false);

thread_local! {
    static TAKEN: Cell<bool> = const { Cell::new(false) };
}

/// Whether Win+V was pressed since the last call.
pub fn win_v_pressed() -> bool {
    PRESSED.swap(false, Ordering::Relaxed)
}

unsafe extern "system" fn hook(code: i32, wp: WPARAM, lp: LPARAM) -> LRESULT {
    unsafe {
        if code == HC_ACTION as i32 {
            let key = &*(lp.0 as *const KBDLLHOOKSTRUCT);
            if key.vkCode == VK_V.0 as u32 {
                let down = matches!(wp.0 as u32, WM_KEYDOWN | WM_SYSKEYDOWN);
                let held = |vk: VIRTUAL_KEY| GetAsyncKeyState(vk.0 as i32) < 0;
                let win = held(VK_LWIN) || held(VK_RWIN);
                let other = held(VK_CONTROL) || held(VK_MENU) || held(VK_SHIFT);
                let mut taken = TAKEN.get();
                let s = step(&mut taken, down, win, other);
                TAKEN.set(taken);
                if s == Step::Fire {
                    let tap = |up: bool| INPUT {
                        r#type: INPUT_KEYBOARD,
                        Anonymous: INPUT_0 {
                            ki: KEYBDINPUT { wVk: NO_KEY, dwFlags: if up { KEYEVENTF_KEYUP } else { KEYBD_EVENT_FLAGS(0) }, ..Default::default() },
                        },
                    };
                    SendInput(&[tap(false), tap(true)], size_of::<INPUT>() as i32);
                    PRESSED.store(true, Ordering::Relaxed);
                }
                if s != Step::Pass {
                    return LRESULT(1);
                }
            }
        }
        CallNextHookEx(None, code, wp, lp)
    }
}

/// Win+V is Clippy's while this lives.
pub struct WinV {
    thread: u32,
    join: Option<JoinHandle<()>>,
}

impl WinV {
    pub fn start() -> Result<WinV> {
        let (tx, rx) = mpsc::channel::<Result<u32, String>>();
        // Its own thread: Windows waits for the hook on every key, so it must answer at once.
        let join = std::thread::Builder::new().name("win-v".into()).spawn(move || unsafe {
            let module = GetModuleHandleW(None).ok().map(Into::into);
            let h = match SetWindowsHookExW(WH_KEYBOARD_LL, Some(hook), module, 0) {
                Ok(h) => h,
                Err(e) => {
                    let _ = tx.send(Err(e.to_string()));
                    return;
                }
            };
            let _ = tx.send(Ok(GetCurrentThreadId()));
            let mut msg = MSG::default();
            while GetMessageW(&mut msg, None, 0, 0).0 > 0 {}
            let _ = UnhookWindowsHookEx(h);
        })?;
        match rx.recv() {
            Ok(Ok(thread)) => Ok(WinV { thread, join: Some(join) }),
            Ok(Err(e)) => bail!("couldn't take Win+V: {e}"),
            Err(_) => bail!("couldn't take Win+V"),
        }
    }
}

impl Drop for WinV {
    fn drop(&mut self) {
        // GetMessageW may not have made the thread's queue yet: then the post fails, so retry.
        for _ in 0..50 {
            if unsafe { PostThreadMessageW(self.thread, WM_QUIT, WPARAM(0), LPARAM(0)) }.is_ok() {
                if let Some(j) = self.join.take() {
                    let _ = j.join();
                }
                return;
            }
            std::thread::sleep(std::time::Duration::from_millis(5));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn win_v_fires_once_and_its_release_stays_ours() {
        let mut t = false;
        assert_eq!(step(&mut t, true, true, false), Step::Fire);
        assert_eq!(step(&mut t, true, true, false), Step::Swallow, "held down");
        assert_eq!(step(&mut t, true, false, false), Step::Swallow, "Win let go first");
        assert_eq!(step(&mut t, false, false, false), Step::Swallow);
        assert_eq!(step(&mut t, true, false, false), Step::Pass, "a plain V types");
        assert_eq!(step(&mut t, false, false, false), Step::Pass);
    }

    #[test]
    fn other_chords_pass() {
        let mut t = false;
        assert_eq!(step(&mut t, true, true, true), Step::Pass, "Win+Shift+V");
        assert_eq!(step(&mut t, true, false, true), Step::Pass, "Ctrl+V");
        assert_eq!(step(&mut t, false, false, false), Step::Pass);
    }

    #[test]
    fn it_starts_and_stops() {
        drop(WinV::start().unwrap());
        assert!(!win_v_pressed());
    }
}
