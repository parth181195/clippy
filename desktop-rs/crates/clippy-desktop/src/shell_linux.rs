//! The desktop's side on GNOME: `io.clippy.App` calls from the extension's top-bar menu and the
//! custom shortcuts. There's no tray icon; the extension's is it.

use std::sync::mpsc::Receiver;

use clippy_core::settings::Settings;
use clippy_platform::bus::Call;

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
}

pub fn install(_settings: &Settings, calls: Receiver<Call>) -> Shell {
    Shell { calls }
}

impl Shell {
    pub fn rebind(&mut self, _settings: &Settings) {}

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
