//! Clippy's desktop app. The GPUI panel comes next; for now this binary checks the core and the
//! Windows capture path against a profile.
//!
//!   clippy [DB]            report what the database holds
//!   clippy --capture [DB]  capture clipboard changes into DB until Ctrl+C (Windows)

use std::path::PathBuf;

use anyhow::{Context, Result};
use clippy_core::db::Db;
use clippy_core::settings::Settings;

/// Development profile: a copy of the real one, so the real history is never touched.
fn dev_db_path() -> Option<PathBuf> {
    std::env::var_os("APPDATA").map(|a| PathBuf::from(a).join("clippy-dev").join("clippy").join("clippy.db"))
}

fn main() -> Result<()> {
    let mut args: Vec<String> = std::env::args().skip(1).collect();
    let capture = args.first().is_some_and(|a| a == "--capture");
    if capture {
        args.remove(0);
    }
    let path = args.first().map(PathBuf::from).or_else(dev_db_path).context("no database path")?;
    let db = Db::open(&path)?;
    let settings = Settings::load(db.conn())?;
    let counts = db.counts()?;
    println!("{}: {} clips ({} favorites)", path.display(), counts.all, counts.favorites);
    if capture {
        run_capture(db, settings)?;
    }
    Ok(())
}

#[cfg(windows)]
fn run_capture(db: Db, settings: Settings) -> Result<()> {
    use std::sync::mpsc;

    use clippy_core::pipeline;
    use clippy_platform::{WatchControl, focused_app, start_clipboard_watcher};

    let control = WatchControl::new(settings.skip_sensitive);
    let (tx, rx) = mpsc::channel();
    let _watcher = start_clipboard_watcher(control, move |ev| {
        let _ = tx.send((ev, focused_app()));
    })?;
    println!("capturing (focused app now: {:?}); Ctrl+C to stop", focused_app());
    for (ev, app) in rx {
        let excluded = db.excluded_apps()?;
        match pipeline::handle(&db, &ev, app.as_deref(), &excluded, settings.history_size)? {
            Some(clip) => {
                let preview = db.list_clips(&Default::default())?.into_iter().find(|c| c.id == clip.id).map(|c| c.preview);
                println!("new #{} {:?} from {:?}: {:?}", clip.id, clip.content_type, app, preview.unwrap_or_default());
                if settings.sound_on_copy && std::env::var_os("CLIPPY_QUIET").is_none() {
                    clippy_platform::play_copy_sound();
                }
            }
            None => println!("seen again or excluded ({app:?})"),
        }
    }
    Ok(())
}

#[cfg(not(windows))]
fn run_capture(_db: Db, _settings: Settings) -> Result<()> {
    anyhow::bail!("capture is Windows-only for now")
}
