//! The copy sound: Clippy's own, the one it bundles on Linux, so it doesn't pass for a notification
//! and doesn't depend on the Windows sound scheme.

use windows::Win32::Media::Audio::{PlaySoundW, SND_ASYNC, SND_MEMORY, SND_NODEFAULT};
use windows::core::PCWSTR;

/// `copy.ogg` as 16-bit PCM, the only thing `PlaySound` reads. Static: it plays after the call returns.
static COPY: &[u8] = include_bytes!("../../../../assets/sounds/copy.wav");

pub fn play_copy_sound() {
    let _ = unsafe { PlaySoundW(PCWSTR(COPY.as_ptr().cast()), None, SND_MEMORY | SND_ASYNC | SND_NODEFAULT) };
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_sound_is_a_whole_pcm_wav() {
        assert_eq!((&COPY[..4], &COPY[8..16]), (&b"RIFF"[..], &b"WAVEfmt "[..]));
        assert_eq!(u32::from_le_bytes(COPY[4..8].try_into().unwrap()) as usize + 8, COPY.len());
        assert_eq!(u16::from_le_bytes([COPY[20], COPY[21]]), 1, "PCM");
    }

    /// Plays it: `cargo test -p clippy-platform hear -- --ignored`.
    #[test]
    #[ignore]
    fn hear() {
        play_copy_sound();
        std::thread::sleep(std::time::Duration::from_secs(2));
    }
}
