//! One Clippy at a time. A second launch tells the running one to show its panel (unless it was
//! started with `--hidden`), then exits, like Electron's `requestSingleInstanceLock`.

use std::thread;

use anyhow::Result;
use windows::Win32::Foundation::{CloseHandle, ERROR_ALREADY_EXISTS, GetLastError, HANDLE, WAIT_OBJECT_0};
use windows::Win32::System::Threading::{
    CreateEventW, CreateMutexW, EVENT_MODIFY_STATE, INFINITE, OpenEventW, SetEvent, WaitForSingleObject,
};
use windows::core::PCWSTR;

pub enum Instance {
    /// This is the only Clippy; keep the guard alive for the app's lifetime.
    First(InstanceGuard),
    /// Another Clippy runs and was told to show its panel (if asked); exit.
    Second,
}

pub struct InstanceGuard {
    _mutex: isize,
}

fn wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain(std::iter::once(0)).collect()
}

/// `name` separates profiles (the dev profile can run beside the real app).
pub fn acquire(name: &str, show_other: bool, on_show_request: impl Fn() + Send + 'static) -> Result<Instance> {
    let mutex_name = wide(&format!("Local\\{name}.Instance"));
    let event_name = wide(&format!("Local\\{name}.ShowPanel"));
    unsafe {
        let mutex = CreateMutexW(None, true, PCWSTR(mutex_name.as_ptr()))?;
        if GetLastError() == ERROR_ALREADY_EXISTS {
            let _ = CloseHandle(mutex);
            // This launch came from the user, so it may take the foreground; hand that right to
            // the running Clippy (ASFW_ANY: we don't know its pid) before asking it to show.
            if show_other {
                super::window::allow_foreground(u32::MAX);
            }
            if show_other && let Ok(event) = OpenEventW(EVENT_MODIFY_STATE, false, PCWSTR(event_name.as_ptr())) {
                let _ = SetEvent(event);
                let _ = CloseHandle(event);
            }
            return Ok(Instance::Second);
        }
        let event = CreateEventW(None, false, false, PCWSTR(event_name.as_ptr()))?;
        let event_raw = event.0 as isize;
        thread::Builder::new().name("single-instance".into()).spawn(move || {
            let event = HANDLE(event_raw as *mut std::ffi::c_void);
            loop {
                if WaitForSingleObject(event, INFINITE) == WAIT_OBJECT_0 {
                    on_show_request();
                } else {
                    break;
                }
            }
        })?;
        Ok(Instance::First(InstanceGuard { _mutex: mutex.0 as isize }))
    }
}
