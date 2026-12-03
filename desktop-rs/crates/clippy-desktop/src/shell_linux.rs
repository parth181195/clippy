//! The desktop's side on GNOME: `io.clippy.App` calls from the extension's top-bar menu and the
//! custom shortcuts, which are written here, and the extension kept in step. There's no tray icon;
//! the extension's is it. Only the stable channel writes to the desktop.

use std::sync::mpsc::Receiver;

use clippy_core::settings::Settings;
use clippy_platform::bus::Call;
use clippy_platform::shortcuts::{self, Chords};

use crate::profile::{CHANNEL, Channel};

pub enum Action {
    TogglePanel,
    ShowPanel,
    HidePanel,
    PasteLast,
    ToggleIncognito,
    OpenCodes,
    TakeScreenshot,
    PickColour,
    ScreenSharing(bool),
    Quit,
}

pub struct Shell {
    calls: Receiver<Call>,
    /// The chords last written, to tell when Settings changed one.
    chords: Chords,
}

/// The chords by v0.4.2's action names.
pub fn chords(s: &Settings) -> Chords {
    [
        ("toggle", &s.hotkey_panel),
        ("paste-last", &s.hotkey_paste_last),
        ("toggle-incognito", &s.hotkey_incognito),
        ("pick-color", &s.hotkey_pick_color),
        ("codes", &s.hotkey_codes),
        ("screenshot", &s.hotkey_screenshot),
    ]
    .map(|(a, c)| (a, c.clone()))
    .to_vec()
}

pub fn install(settings: &Settings, calls: Receiver<Call>) -> Shell {
    let chords = chords(settings);
    if CHANNEL == Channel::Stable {
        shortcuts::install(chords.clone());
        std::thread::spawn(clippy_platform::extension::ensure);
    }
    Shell { calls, chords }
}

impl Shell {
    pub fn rebind(&mut self, settings: &Settings) {
        let now = chords(settings);
        if now != self.chords && CHANNEL == Channel::Stable {
            shortcuts::install(now.clone());
        }
        self.chords = now;
    }

    pub fn poll(&self) -> Vec<Action> {
        self.calls
            .try_iter()
            .map(|c| match c {
                Call::TogglePanel => Action::TogglePanel,
                Call::Show => Action::ShowPanel,
                Call::Hide => Action::HidePanel,
                Call::PasteLast => Action::PasteLast,
                Call::ToggleIncognito => Action::ToggleIncognito,
                Call::PickColor => Action::PickColour,
                Call::ScreenSharing(on) => Action::ScreenSharing(on),
                Call::OpenCodes => Action::OpenCodes,
                Call::TakeScreenshot => Action::TakeScreenshot,
                Call::Quit => Action::Quit,
            })
            .collect()
    }
}
