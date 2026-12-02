//! Pick a colour from the screen: stored as a colour clip from "color picker", with the copy
//! sound. Port of 0.5's `PickFlow` (`shell/colour_picker.dart`).

use clippy_core::db::Db;

use super::*;

/// How long the picker waits, as 0.5's portal call does.
const PICK_WITHIN: Duration = Duration::from_secs(60);

/// v0.4.2's form: `#rrggbb`, lower case, so a colour picked in either app is the same clip.
pub(super) fn picked_hex((r, g, b): (u8, u8, u8)) -> String {
    format!("#{r:02x}{g:02x}{b:02x}")
}

/// Stores a picked colour; one that's already there moves to the top. Returns its id.
pub(super) fn store_picked(db: &Db, hex: &str, now: i64) -> anyhow::Result<i64> {
    let ins = db.insert_clip(ContentType::Color, hex.as_bytes(), "text/plain", hex, Some("color picker"), now, None, None)?;
    if !ins.was_new {
        db.bump_clip(ins.id, now)?;
    }
    Ok(ins.id)
}

impl Panel {
    /// Ctrl+K's "Pick colour from screen" and colour detail's "Pick another": the panel steps
    /// aside and comes back with the colour, or without one.
    pub(super) fn pick_from_panel(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        if self.pick_busy {
            return;
        }
        self.pick_busy = true;
        let in_detail = self.view == View::Colour;
        self.hide(true, cx);
        cx.spawn_in(window, async move |this, cx| {
            // The panel stays out of the frozen screen.
            cx.background_executor().timer(Duration::from_millis(250)).await;
            let picked = cx.background_executor().spawn(async { pick() }).await;
            let _ = this.update_in(cx, |p, window, cx| {
                p.pick_busy = false;
                let stored = p.keep_picked(picked, cx);
                if in_detail && let Ok(Some((id, _))) = &stored {
                    p.open_colour(*id, cx);
                }
                p.show(window, cx); // whatever happened, the panel comes back
                match stored {
                    Ok(Some((_, hex))) => p.show_toast(&format!("Picked {hex}"), false, cx),
                    Ok(None) => {}
                    Err(why) => p.show_toast(why, true, cx),
                }
            });
        })
        .detach();
    }

    /// The chord: stored, but the panel isn't opened.
    pub fn pick_from_shortcut(&mut self, cx: &mut Context<Self>) {
        if self.pick_busy {
            return;
        }
        self.pick_busy = true;
        cx.spawn(async move |this, cx| {
            let picked = cx.background_executor().spawn(async { pick() }).await;
            let _ = this.update(cx, |p, cx| {
                p.pick_busy = false;
                if let Err(why) = p.keep_picked(picked, cx) {
                    eprintln!("clippy: {why}");
                }
            });
        })
        .detach();
    }

    fn keep_picked(&mut self, picked: Result<Option<(u8, u8, u8)>, &'static str>, cx: &mut Context<Self>) -> Result<Option<(i64, String)>, &'static str> {
        let Some(rgb) = picked? else { return Ok(None) };
        let hex = picked_hex(rgb);
        let stored = {
            let db = self.db.lock().unwrap();
            store_picked(&db, &hex, now_ms())
        };
        let id = stored.map_err(|_| "Couldn’t keep the colour")?;
        if self.settings.sound_on_copy {
            #[cfg(windows)]
            clippy_platform::play_copy_sound();
        }
        self.refresh(cx);
        if self.index_of(id).is_some() {
            self.selected = Some(id);
        }
        cx.notify();
        Ok(Some((id, hex)))
    }
}

fn pick() -> Result<Option<(u8, u8, u8)>, &'static str> {
    #[cfg(windows)]
    return clippy_platform::pick_colour(PICK_WITHIN).map_err(|_| "Couldn’t read the screen");
    #[cfg(not(windows))]
    {
        let _ = PICK_WITHIN;
        Err("Picking a colour isn’t available here yet")
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_colour_picked_twice_is_one_clip_moved_up() {
        let db = Db::open_in_memory().unwrap();
        let hex = picked_hex((0xE9, 0x56, 0x78));
        assert_eq!(hex, "#e95678");
        let a = store_picked(&db, &hex, 1).unwrap();
        let b = store_picked(&db, "#000000", 2).unwrap();
        assert_eq!(store_picked(&db, &hex, 3).unwrap(), a);
        assert_ne!(a, b);
        let row = db.summary_of(a).unwrap().unwrap();
        assert_eq!((row.created_at, row.source_app.as_deref()), (3, Some("color picker")));
        assert_eq!(db.history_count().unwrap(), 2);
    }
}
