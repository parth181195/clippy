//! Link previews in the panel: each new link is fetched once while the setting is on, the result
//! stored whatever it was and never retried; turning the setting on fills in the 60 newest links
//! without one. Port of 0.5's `links/previews.dart`.

use super::*;

impl Panel {
    /// Fetches `id`'s preview once, off the UI thread; a no-op when off, already tried, or not a
    /// link. A preview that lands re-lists the panel in place.
    pub(super) fn ensure_preview(&mut self, id: i64, cx: &mut Context<Self>) {
        if !self.settings.link_previews_enabled || !self.previews_inflight.insert(id) {
            return;
        }
        let url = self.db.lock().unwrap().link_needing_preview(id).ok().flatten();
        let Some(url) = url else {
            self.previews_inflight.remove(&id);
            return;
        };
        let task = cx.background_executor().spawn(async move { crate::links::fetch_preview(&url) });
        cx.spawn(async move |this, cx| {
            let p = task.await;
            let _ = this.update(cx, |panel, cx| {
                panel.previews_inflight.remove(&id);
                // The clip may have gone meanwhile: then its row can't be saved, and that's fine.
                let saved = panel.db.lock().unwrap().save_preview(id, p.status, p.title.as_deref(), p.description.as_deref(), p.icon_png.as_deref(), now_ms());
                if saved.is_ok() && p.status == "ok" {
                    let old = panel.favicons.remove(&id).flatten();
                    panel.stale_images.extend(old);
                    panel.refresh(cx);
                }
            });
        })
        .detach();
    }

    /// The newest 60 links without a preview, a few at a time.
    pub(super) fn backfill_previews(&mut self, cx: &mut Context<Self>) {
        if !self.settings.link_previews_enabled {
            return;
        }
        let ids = self.db.lock().unwrap().links_without_preview(60).unwrap_or_default();
        cx.spawn(async move |this, cx| {
            for chunk in ids.chunks(4) {
                let more = this.update(cx, |p, cx| {
                    for &id in chunk {
                        p.ensure_preview(id, cx);
                    }
                    p.settings.link_previews_enabled
                });
                if !matches!(more, Ok(true)) {
                    break;
                }
                // Each fetch takes at most 3 s.
                cx.background_executor().timer(Duration::from_secs(3)).await;
            }
        })
        .detach();
    }
}
