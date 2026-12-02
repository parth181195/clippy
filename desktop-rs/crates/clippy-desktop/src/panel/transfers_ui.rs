//! The transfers pane: a 460 px column beside the list, or rows above the footer docked. Done
//! rows say so for 1.5 s; failed ones keep their reason and, going out, Retry. Port of 0.5's
//! `panel/transfers_pane.dart`.

use clippy_sync::transfers::Status;
use gpui_kit::ElementId;

use super::*;

/// "6.1 MB", "340 KB", "12 bytes".
fn size_text(bytes: u64) -> String {
    if bytes >= 1024 * 1024 {
        format!("{:.1} MB", bytes as f64 / (1024.0 * 1024.0))
    } else if bytes >= 1024 {
        format!("{} KB", (bytes as f64 / 1024.0).round())
    } else {
        format!("{bytes} bytes")
    }
}

/// "6.1 of 9.4 MB": the unit once, the total's.
fn progress_text(moved: u64, size: u64) -> String {
    if size >= 1024 * 1024 {
        let mb = |b: u64| b as f64 / (1024.0 * 1024.0);
        format!("{:.1} of {:.1} MB", mb(moved), mb(size))
    } else if size >= 1024 {
        format!("{} of {} KB", (moved as f64 / 1024.0).round(), (size as f64 / 1024.0).round())
    } else {
        format!("{moved} of {size} bytes")
    }
}

impl Panel {
    pub(super) fn render_transfers(&mut self, vertical: bool, cx: &mut Context<Self>) -> Option<AnyElement> {
        let rows = self.sync.as_ref()?.transfer_rows();
        if rows.is_empty() {
            return None;
        }
        let t = theme(cx).clone();
        let running = rows.iter().filter(|r| r.status == Status::Running).count();
        let waiting = rows.iter().filter(|r| r.status == Status::Waiting).count();
        let soft = t.ink(t.t3);
        let list: Vec<AnyElement> = rows
            .into_iter()
            .map(|r| {
                let (failed, done) = (r.status == Status::Failed, r.status == Status::Done);
                let glyph_name = if failed { "warn" } else if r.outbound { "up" } else { "down" };
                let place = format!("{} {}", if r.outbound { "to" } else { "from" }, r.device_name);
                let detail = if done {
                    format!("{} · {}", if r.outbound { "Sent" } else { "Received" }, size_text(r.size))
                } else if failed {
                    String::new()
                } else if r.status == Status::Waiting {
                    "Waiting for a slot".into()
                } else {
                    let left = r.eta_secs.map_or(String::new(), |s| if s < 1 { " · <1 s left".into() } else { format!(" · {s} s left") });
                    format!("{}{left}", progress_text(r.moved, r.size))
                };
                let (id_x, id_retry) = (r.id.clone(), r.id.clone());
                // × dismisses a settled row, or cancels one that's moving (it tells the phone).
                let x = icon_btn(
                    ElementId::Name(format!("transfer-x-{}", r.id).into()),
                    "x",
                    false,
                    22.0,
                    22.0,
                    4.0,
                    12.0,
                    cx.listener(move |p, _: &ClickEvent, _, cx| {
                        if let Some(s) = p.sync.as_mut() {
                            s.cancel_transfer(&id_x);
                        }
                        cx.notify();
                    }),
                    cx,
                )
                .tooltip(tip(if failed || done { "Dismiss" } else { "Cancel" }, ""));
                let progress = if r.size == 0 { 0.0 } else if done { 1.0 } else { r.moved as f32 / r.size as f32 };
                let second: AnyElement = if failed {
                    div()
                        .flex()
                        .items_center()
                        .child(sans(12.0, W4, t.warnt).flex_1().min_w_0().truncate().child(format!("{} · {place}", r.failure.clone().unwrap_or_default())))
                        .when(r.outbound, |d| {
                            d.child(text_btn(
                                ElementId::Name(format!("transfer-retry-{}", r.id).into()),
                                "Retry",
                                "",
                                22.0,
                                Some(Box::new(cx.listener(move |p, _: &ClickEvent, _, cx| {
                                    if let Some(s) = p.sync.as_mut() {
                                        s.retry_transfer(&id_retry, now_ms());
                                    }
                                    cx.notify();
                                }))),
                                cx,
                            ))
                        })
                        .into_any_element()
                } else {
                    div()
                        .flex()
                        .items_center()
                        .gap(px(10.0))
                        .child(div().flex_1().h(px(2.0)).rounded(px(1.0)).bg(t.ink(0.12)).child(div().h_full().w(relative(progress)).bg(t.ink(0.8))))
                        .child(sans(12.0, W4, soft).w(px(72.0)).flex_none().truncate().child(place))
                        .into_any_element()
                };
                div()
                    .pb(px(4.0))
                    .flex()
                    .flex_col()
                    .child(
                        div()
                            .h(px(22.0))
                            .flex()
                            .items_center()
                            .child(glyph(glyph_name, 14.0, if failed { t.warnt } else { t.ink(t.t2) }))
                            .child(div().w(px(8.0)))
                            .child(sans(13.0, W4, t.fg).flex_1().min_w_0().truncate().child(r.name.clone()))
                            .when(!detail.is_empty(), |d| d.child(div().w(px(8.0))).child(sans(12.0, W4, soft).flex_none().child(detail)))
                            .child(x),
                    )
                    .child(div().pl(px(22.0)).child(second))
                    .into_any_element()
            })
            .collect();
        Some(if vertical {
            div()
                .flex_none()
                .pt(px(6.0))
                .px(px(16.0))
                .pb(px(6.0))
                .border_t_1()
                .border_color(t.ink(t.hl))
                .child(div().id("transfers-rows").max_h(px(46.0 * 4.0)).overflow_y_scroll().flex().flex_col().children(list))
                .into_any_element()
        } else {
            let mut summary = format!("{running} of 4 slots in use");
            if waiting > 0 {
                summary.push_str(&format!(" · {waiting} waiting"));
            }
            div()
                .w(px(460.0))
                .flex_none()
                .pt(px(12.0))
                .px(px(16.0))
                .pb(px(12.0))
                .border_r_1()
                .border_color(t.ink(t.hl))
                .flex()
                .flex_col()
                .child(div().flex().items_baseline().gap(px(10.0)).child(sans(13.0, W5, t.fg).child("Transfers")).child(sans(12.0, W4, soft).truncate().child(summary)))
                .child(div().h(px(8.0)))
                .child(div().id("transfers-list").flex_1().min_h_0().overflow_y_scroll().flex().flex_col().children(list))
                .into_any_element()
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sizes_read_as_people_say_them() {
        assert_eq!(size_text(12), "12 bytes");
        assert_eq!(size_text(348_160), "340 KB");
        assert_eq!(size_text(6_396_314), "6.1 MB");
        assert_eq!(progress_text(6_396_314, 9_856_614), "6.1 of 9.4 MB");
        assert_eq!(progress_text(1024, 4096), "1 of 4 KB");
    }
}
