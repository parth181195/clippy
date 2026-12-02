//! Pause capture, resuming by itself after a while. Port of `desktop/electron/incognito.ts`.
//!
//! Electron arms a timer; here the owner calls [`Incognito::tick`] (the app does once a second),
//! which keeps this type free of threads and easy to test.

use crate::model::IncognitoState;

#[derive(Debug, Clone)]
pub struct Incognito {
    active: bool,
    ends_at: Option<i64>,
    auto_disable_ms: i64,
}

impl Incognito {
    pub fn new(auto_disable_secs: i64) -> Incognito {
        Incognito { active: false, ends_at: None, auto_disable_ms: auto_disable_secs * 1000 }
    }

    pub fn set_auto_disable_secs(&mut self, secs: i64) {
        self.auto_disable_ms = secs * 1000;
    }

    pub fn is_active(&self) -> bool {
        self.active
    }

    pub fn state(&self) -> IncognitoState {
        IncognitoState { on: self.active, ends_at: self.ends_at }
    }

    /// Turns it on (with a resume deadline) or off. Returns the new on/off state.
    pub fn toggle(&mut self, now: i64) -> bool {
        if self.active {
            self.active = false;
            self.ends_at = None;
        } else {
            self.active = true;
            self.ends_at = Some(now + self.auto_disable_ms);
        }
        self.active
    }

    /// Resumes capture once the deadline passed. Returns true when that just happened.
    pub fn tick(&mut self, now: i64) -> bool {
        match self.ends_at {
            Some(end) if self.active && now >= end => {
                self.active = false;
                self.ends_at = None;
                true
            }
            _ => false,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn toggles_and_resumes_on_time() {
        let mut i = Incognito::new(300);
        assert!(i.toggle(1_000));
        assert_eq!(i.state().ends_at, Some(301_000));
        assert!(!i.tick(300_999));
        assert!(i.tick(301_000));
        assert!(!i.is_active());
        assert!(!i.tick(400_000));
    }

    #[test]
    fn toggling_off_clears_the_deadline() {
        let mut i = Incognito::new(60);
        i.toggle(0);
        assert!(!i.toggle(10));
        assert_eq!(i.state(), IncognitoState { on: false, ends_at: None });
    }
}
