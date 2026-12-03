//! Sync in the panel: Pair a phone, the footer's caption, Send to phone, and Settings › Devices.
//! Port of 0.5's `panel/pair_view.dart`, `sync_caption.dart`, `send_to_phone.dart` and
//! `settings/devices_section.dart`.

use clippy_sync::service::{Delivery, PairingState, PhoneStatus, Policy, SendResult};
use clippy_sync::store::PairedDevice;
use gpui_kit::ElementId;
use sha2::{Digest, Sha256};

use super::*;
use crate::controls::{group, groups};
use crate::meta::relative_time;
use crate::ui::mono;

const MONTHS: [&str; 12] = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];

/// "3F2A 9C1B": the first 4 bytes of sha256(pubkey), to compare with the phone.
fn key_fingerprint(pubkey: &[u8]) -> String {
    let h = hex::encode_upper(&Sha256::digest(pubkey)[..4]);
    format!("{} {}", &h[..4], &h[4..])
}

/// What went and what waits are told apart.
fn sent_text(sent: usize, queued: usize, of: usize, phone: Option<&str>) -> (String, bool) {
    match phone {
        None => ("Nothing chosen can go to your phone".into(), true),
        Some(p) if sent == 0 => (format!("{queued} of {of} will go when {p} connects"), false),
        Some(p) if queued == 0 => (format!("Sent {sent} of {of} to {p}"), false),
        Some(p) => (format!("Sent {sent} of {of} to {p} · {queued} will go when it connects"), false),
    }
}

#[cfg(test)]
mod send_tests {
    use super::sent_text;

    #[test]
    fn what_went_and_what_waits() {
        assert_eq!(sent_text(0, 0, 2, None), ("Nothing chosen can go to your phone".into(), true));
        assert_eq!(sent_text(0, 2, 3, Some("Pixel 8")).0, "2 of 3 will go when Pixel 8 connects");
        assert_eq!(sent_text(3, 0, 4, Some("Pixel 8")).0, "Sent 3 of 4 to Pixel 8");
        assert_eq!(sent_text(1, 2, 4, Some("Pixel 8")).0, "Sent 1 of 4 to Pixel 8 · 2 will go when it connects");
    }
}

/// A phone's sub-line: "Android 15 · Clippy 0.4.0 · paired 12 Oct 2026 · key 3F2A 9C1B".
fn phone_details(d: &PairedDevice) -> String {
    let at = chrono::DateTime::from_timestamp_millis(d.paired_at).map(|t| t.with_timezone(&chrono::Local));
    let mut parts = vec![d.os.clone().filter(|o| !o.is_empty()).unwrap_or_else(|| "Android".into())];
    if let Some(v) = d.app_version.clone().filter(|v| !v.is_empty()) {
        parts.push(format!("Clippy {v}"));
    }
    if let Some(at) = at {
        use chrono::Datelike;
        parts.push(format!("paired {} {} {}", at.day(), MONTHS[at.month0() as usize], at.year()));
    }
    parts.push(if d.pubkey.len() == 32 { format!("key {}", key_fingerprint(&d.pubkey)) } else { "no key yet".into() });
    parts.join(" · ")
}

/// "just now" under 5 s, then "N s ago", then the cards' steps.
pub(super) fn ago(ms: i64, now: i64) -> String {
    let s = (now - ms) / 1000;
    if s < 5 {
        return "just now".into();
    }
    if s < 60 {
        return format!("{s} s ago");
    }
    let r = relative_time(ms, now);
    let mut c = r.chars();
    c.next().map(|f| f.to_lowercase().collect::<String>() + c.as_str()).unwrap_or_default()
}

fn clips(n: i64) -> String {
    format!("{n} {}", if n == 1 { "clip" } else { "clips" })
}

/// A QR code's modules, row by row: `width` a side, true is dark.
pub(super) struct Qr {
    width: usize,
    dark: Vec<bool>,
}

fn qr(text: &str) -> Option<Qr> {
    let code = qrcode::QrCode::with_error_correction_level(text.as_bytes(), qrcode::EcLevel::M).ok()?;
    let dark = code.to_colors().into_iter().map(|c| c == qrcode::Color::Dark).collect();
    Some(Qr { width: code.width(), dark })
}

/// The modules on whatever is behind: each a whole number of pixels, centred, with a quiet zone
/// of 2. `dim` fades them to 15%.
fn qr_marks(qr: Arc<Qr>, dim: bool) -> impl IntoElement {
    gpui_kit::canvas(
        |_, _, _| {},
        move |b, _, window, _| {
            let (w, h) = (f32::from(b.size.width), f32::from(b.size.height));
            let n = qr.width as f32;
            let side = (w.min(h) / (n + 4.0)).floor();
            if side < 1.0 {
                return;
            }
            let (left, top) = (((w - side * n) / 2.0).floor(), ((h - side * n) / 2.0).floor());
            let ink = gpui_kit::rgba(if dim { 0x00000026 } else { 0x000000FF });
            for (i, _) in qr.dark.iter().enumerate().filter(|(_, dark)| **dark) {
                let (r, c) = ((i / qr.width) as f32, (i % qr.width) as f32);
                let at = b.origin + point(px(left + c * side), px(top + r * side));
                window.paint_quad(gpui_kit::fill(gpui_kit::Bounds { origin: at, size: gpui_kit::size(px(side), px(side)) }, ink));
            }
        },
    )
    .size_full()
}

/// Settings › Devices' own state.
#[derive(Default)]
pub(super) struct DevicesUi {
    selected: Option<String>,
    renaming: Option<String>,
    name_input: Option<Entity<InputState>>,
    confirming: Option<String>,
}

impl Panel {
    /// What the person chose that sync reads: auto-sync both ways, and the THEME it sends.
    fn sync_policy(&self, cx: &App) -> Policy {
        let os_light = matches!(cx.window_appearance(), gpui_kit::WindowAppearance::Light | gpui_kit::WindowAppearance::VibrantLight);
        let s = &self.settings;
        let mode = match s.theme.as_str() {
            "dark" | "light" | "oled" => s.theme.clone(),
            _ if os_light => "light".into(),
            _ => "oled".into(),
        };
        let accent = s.accent_rgb().map(|[r, g, b]| format!("#{r:02X}{g:02X}{b:02X}"));
        Policy { auto_sync_outgoing: s.auto_sync_outgoing, auto_sync_incoming: s.auto_sync_incoming, theme_mode: mode, accent }
    }

    /// Takes in what the phones said; the UI redraws when anything it shows changed.
    pub fn poll_sync(&mut self, cx: &mut Context<Self>) {
        let policy = self.sync_policy(cx);
        let Some(sync) = self.sync.as_mut() else { return };
        let theme = (policy.theme_mode.clone(), policy.accent.clone());
        if self.pushed_theme.as_ref() != Some(&theme) {
            sync.push_theme(&policy);
            self.pushed_theme = Some(theme);
        }
        let notices = sync.poll(now_ms(), &policy);
        let changed = std::mem::take(&mut sync.changed);
        if !notices.is_empty() {
            self.refresh(cx);
        }
        // A link from the phone gets its preview too.
        for n in notices {
            let clippy_sync::service::Notice::RemoteClip(id) = n;
            self.ensure_preview(id, cx);
        }
        if changed {
            cx.notify();
        }
    }

    /// `--sync-probe <dir>` (tests; desktop_flutter/tool/it/sync.sh): the commands appended to
    /// `<dir>/cmd`, one a line: `pair` (writes qr.json), `send <clipId> [deviceId]`,
    /// `unpair <deviceId>`, `retry`, `theme`. Results are logged, never the QR or a key.
    #[cfg(target_os = "linux")]
    pub fn sync_probe(&mut self, dir: std::path::PathBuf, cx: &mut Context<Self>) {
        use clippy_platform::log;
        let cmd = dir.join("cmd");
        if !cmd.exists() {
            let _ = std::fs::write(&cmd, "");
        }
        cx.spawn(async move |panel, cx| {
            let mut read = 0;
            loop {
                cx.background_executor().timer(std::time::Duration::from_millis(100)).await;
                let all = std::fs::read_to_string(&cmd).unwrap_or_default();
                // The last line may still be being written.
                let end = all.rfind('\n').map_or(0, |i| i + 1);
                let lines = all.get(read..end).unwrap_or_default().to_string();
                read = read.max(end);
                for line in lines.lines().filter(|l| !l.is_empty()) {
                    if panel.update(cx, |p, cx| p.sync_probe_run(line, &dir, cx)).is_err() {
                        return;
                    }
                }
            }
        })
        .detach();
        log("[sync] probe ready");
    }

    #[cfg(target_os = "linux")]
    fn sync_probe_run(&mut self, line: &str, dir: &std::path::Path, cx: &mut Context<Self>) {
        use clippy_platform::log;
        let policy = self.sync_policy(cx);
        let Some(sync) = self.sync.as_mut() else { return };
        let parts: Vec<&str> = line.split_whitespace().collect();
        match parts[..] {
            ["pair"] => {
                sync.begin_pairing(now_ms());
                match sync.pairing() {
                    Some(PairingState::Waiting { qr_json, .. }) => {
                        let _ = std::fs::write(dir.join("qr.json"), qr_json);
                        log("[sync] pair waiting");
                    }
                    Some(PairingState::Failed(why)) => log(&format!("[sync] pair failed: {why}")),
                    _ => log("[sync] pair failed"),
                }
            }
            ["send", id, ref device @ ..] => {
                let r = sync.send(id.parse().unwrap_or(0), device.first().copied(), now_ms());
                let r = match r {
                    SendResult::Sent(_) => "Sent",
                    SendResult::Queued(_) => "Queued",
                    SendResult::Transferring(_) => "Transferring",
                    SendResult::Refused(_) => "Refused",
                };
                log(&format!("[sync] send {id} {r}"));
            }
            ["unpair", id] => {
                sync.unpair(id, now_ms());
                log(&format!("[sync] unpaired {id}"));
            }
            ["retry"] => log(&format!("[sync] retry {:?}", sync.retry(now_ms()))),
            ["theme"] => {
                sync.push_theme(&policy);
                log("[sync] theme sent");
            }
            _ => {}
        }
        cx.notify();
    }

    /// A new capture goes to every connected phone.
    pub(super) fn sync_local_clip(&mut self, id: i64, cx: &App) {
        let policy = self.sync_policy(cx);
        if let Some(sync) = self.sync.as_mut() {
            sync.on_local_clip(id, &policy, now_ms());
        }
    }

    /// Sends one clip and says what happened.
    pub(super) fn send_to_phone(&mut self, id: i64, device: Option<&str>, cx: &mut Context<Self>) {
        let Some(sync) = self.sync.as_mut() else { return self.show_toast("No phone paired", true, cx) };
        match sync.send(id, device, now_ms()) {
            SendResult::Sent(phone) => self.show_toast(&format!("Sent to {phone}"), false, cx),
            SendResult::Queued(phone) => self.show_toast(&format!("Queued for {phone} · it’s offline"), false, cx),
            SendResult::Transferring(phone) => self.show_toast(&format!("Sending to {phone}…"), false, cx),
            SendResult::Refused(m) => {
                self.show_toast(&m, true, cx);
                if let Some(ts) = self.toast.as_mut() {
                    ts.pair = m == "No phone paired";
                }
            }
        }
    }

    /// "Send to Pixel 8" with one phone paired, else "Send to phone"; images and files add their
    /// limit.
    pub(super) fn send_label(&self, c: &ClipDto) -> String {
        let phones = self.sync.as_ref().map(|s| s.phones()).unwrap_or_default();
        let base = match phones.as_slice() {
            [one] => format!("Send to {}", one.device.label()),
            _ => "Send to phone".into(),
        };
        if matches!(c.content_type, ContentType::Image | ContentType::File) { format!("{base} · up to 10 MB") } else { base }
    }

    /// Multi-select's Send: the chosen clips that may sync, then "Sent 3 of 4 to Pixel 8".
    pub(super) fn send_chosen(&mut self, cx: &mut Context<Self>) {
        let ids = self.chosen();
        let (mut sent, mut queued, mut phone) = (0, 0, None);
        for &id in &ids {
            let clip = self.db.lock().unwrap().summary_of(id).ok().flatten();
            if !clip.is_some_and(|c| !is_masked_clip(&c)) {
                continue;
            }
            let Some(sync) = self.sync.as_mut() else { break };
            match sync.send(id, None, now_ms()) {
                SendResult::Sent(p) | SendResult::Transferring(p) => {
                    sent += 1;
                    phone = Some(p);
                }
                SendResult::Queued(p) => {
                    queued += 1;
                    phone = Some(p);
                }
                SendResult::Refused(_) => {}
            }
        }
        let (text, warn) = sent_text(sent, queued, ids.len(), phone.as_deref());
        self.show_toast(&text, warn, cx);
    }

    /// Spotlight's Phone row: what's known about this clip and the phone, or None to hide it.
    pub(super) fn phone_row(&self, c: &ClipDto) -> Option<(String, bool)> {
        let sync = self.sync.as_ref()?;
        if sync.phones().is_empty() {
            return None;
        }
        let now = now_ms();
        Some(match sync.delivery_of(c.id)? {
            Delivery::Sending(p) => (format!("Sending to {p}…"), false),
            Delivery::SentTo(p, at) => (format!("Sent to {p} · {}", ago(*at, now)), false),
            Delivery::WaitingFor(p) => (format!("Not delivered · {p} offline · will retry"), true),
            Delivery::NotDelivered(_, reason) => (format!("Not delivered · {reason}"), true),
            Delivery::NeverSyncs => ("Never syncs · hidden clip".into(), false),
            Delivery::TooBigToAutoSync => ("Not synced · over 4 KB · Ctrl Shift S sends it".into(), false),
        })
    }

    // ── Pair a phone ──

    pub(super) fn open_pair(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let Some(sync) = self.sync.as_mut() else { return };
        self.pair_had_phone = !sync.phones().is_empty();
        if !matches!(sync.pairing(), Some(PairingState::Waiting { .. })) {
            sync.begin_pairing(now_ms());
        }
        self.overlay = None;
        self.view = View::Pair;
        window.focus(&self.focus, cx);
        cx.notify();
    }

    /// Leaving before a phone connects cancels the code.
    pub(super) fn close_pair(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        if let Some(sync) = self.sync.as_mut()
            && !matches!(sync.pairing(), Some(PairingState::Paired(_)))
        {
            sync.cancel_pairing(now_ms());
        }
        self.view = View::List;
        self.search.update(cx, |s, cx| s.focus(window, cx));
        cx.notify();
    }

    pub(super) fn pair_key(&mut self, ev: &KeyDownEvent, window: &mut Window, cx: &mut Context<Self>) -> bool {
        let ks = &ev.keystroke;
        let paired = self.sync.as_ref().and_then(|s| s.pairing().cloned());
        match ks.key.as_str() {
            "escape" => self.close_pair(window, cx),
            "r" if ks.modifiers.control && !matches!(paired, Some(PairingState::Paired(_))) => {
                if let Some(s) = self.sync.as_mut() {
                    s.begin_pairing(now_ms());
                }
                cx.notify();
            }
            "enter" if matches!(paired, Some(PairingState::Paired(_))) => self.close_pair(window, cx),
            "f2" => {
                if let Some(PairingState::Paired(d)) = paired {
                    self.close_pair(window, cx);
                    self.rename_phone_in_settings(&d.device_id, window, cx);
                }
            }
            _ => return false,
        }
        true
    }

    fn rename_phone_in_settings(&mut self, device_id: &str, window: &mut Window, cx: &mut Context<Self>) {
        self.open_settings(window, cx);
        self.update_settings(|s| s.ui_settings_section = "devices".into(), cx);
        self.start_phone_rename(device_id, window, cx);
    }

    fn qr(&mut self, json: &str) -> Option<Arc<Qr>> {
        if let Some((key, code)) = &self.qr_cache
            && key == json
        {
            return Some(code.clone());
        }
        let code = Arc::new(qr(json)?);
        self.qr_cache = Some((json.to_string(), code.clone()));
        Some(code)
    }

    pub(super) fn render_pair(&mut self, cx: &mut Context<Self>) -> AnyElement {
        let t = theme(cx).clone();
        let now = now_ms();
        let state = self.sync.as_ref().and_then(|s| s.pairing().cloned());
        let waiting = match &state {
            Some(PairingState::Waiting { qr_json, expires_at, host, host_name, .. }) => Some((qr_json.clone(), *expires_at, host.clone(), host_name.clone())),
            _ => None,
        };
        let expired = matches!(state, Some(PairingState::Expired)) || waiting.as_ref().is_some_and(|w| now > w.1);
        let title = match &state {
            Some(PairingState::Paired(d)) => format!("Paired with {}", d.label()),
            Some(PairingState::Failed(_)) => "Couldn’t start pairing".into(),
            _ if expired => "That code timed out".into(),
            _ if self.pair_had_phone => "Pair another phone".into(),
            _ => "Pair a phone".into(),
        };
        let muted = |s: &str| sans(13.0, W4, t.ink(t.t2)).line_height(px(20.0)).child(s.to_string());
        let vertical = self.layout() == layouts::Layout::Vertical;
        // Short of room beside the list, the tile gives up height.
        let square = || div().w(px(256.0)).h(px(256.0)).when(!vertical, |d| d.h_full().max_h(px(256.0))).flex_none().rounded(px(4.0));
        let tile: AnyElement = match (&state, &waiting) {
            (Some(PairingState::Paired(_)), _) => square()
                .bg(t.ink(0.04))
                .flex()
                .flex_col()
                .items_center()
                .justify_center()
                .child(sans(24.0, W6, t.ok).child("✓"))
                .child(div().h(px(8.0)))
                .child(sans(14.0, W6, t.fg).child("Paired"))
                .into_any_element(),
            (_, Some((json, ..))) => {
                let code = self.qr(json);
                square()
                    .relative()
                    .bg(gpui_kit::rgb(0xFFFFFF))
                    .when_some(code, |d, code| d.child(qr_marks(code, expired)))
                    .when(expired, |d| {
                        d.child(
                            div()
                                .absolute()
                                .inset_0()
                                .flex()
                                .flex_col()
                                .items_center()
                                .justify_center()
                                .child(sans(14.0, W6, gpui_kit::rgb(0x000000)).child("Code expired"))
                                .child(div().h(px(6.0)))
                                .child(sans(12.0, W4, gpui_kit::rgb(0x000000)).child("New code Ctrl R")),
                        )
                    })
                    .into_any_element()
            }
            _ => square().bg(t.ink(0.04)).into_any_element(),
        };
        let mut body: Vec<AnyElement> = vec![sans(18.0, W6, t.fg).child(title).into_any_element(), div().h(px(12.0)).into_any_element()];
        match &state {
            Some(PairingState::Paired(d)) => {
                let id = d.device_id.clone();
                body.push(
                    div()
                        .flex()
                        .items_center()
                        .gap(px(8.0))
                        .child(state_dot(Dot::Ok, cx))
                        .child(muted(&format!("{} · synced just now", d.label())))
                        .into_any_element(),
                );
                body.push(div().h(px(8.0)).into_any_element());
                body.push(muted("Text clips sync automatically over your network, end-to-end encrypted. Send images and files with Ctrl Shift S.").into_any_element());
                body.push(div().h(px(14.0)).into_any_element());
                body.push(
                    div()
                        .flex()
                        .gap(px(6.0))
                        .child(primary_btn("pair-done", "Done", "↵", 28.0, None, cx.listener(|p, _: &ClickEvent, w, cx| p.close_pair(w, cx)), cx))
                        .child(text_btn(
                            "pair-rename",
                            "Rename",
                            "F2",
                            28.0,
                            Some(Box::new(cx.listener(move |p, _: &ClickEvent, w, cx| {
                                p.close_pair(w, cx);
                                p.rename_phone_in_settings(&id, w, cx);
                            }))),
                            cx,
                        ))
                        .into_any_element(),
                );
            }
            Some(PairingState::Failed(reason)) => {
                body.push(sans(13.0, W4, t.warnt).line_height(px(20.0)).child(reason.clone()).into_any_element());
                body.push(div().h(px(8.0)).into_any_element());
                body.push(muted("Try again with Ctrl R.").into_any_element());
            }
            _ if expired => {
                body.push(
                    muted("Codes last a minute. Both devices need the same Wi-Fi, and a firewall must let the phone reach this computer on TCP port 43117.")
                        .into_any_element(),
                );
            }
            _ => {
                for (i, step) in ["Open Clippy on your Android phone", "Tap Pair with desktop", "Point the camera at this code"].iter().enumerate() {
                    body.push(
                        div()
                            .pb(px(4.0))
                            .flex()
                            .child(mono(12.0, W4, t.ink(t.t3)).w(px(18.0)).flex_none().child((i + 1).to_string()))
                            .child(muted(step))
                            .into_any_element(),
                    );
                }
                body.push(div().h(px(8.0)).into_any_element());
                if let Some((_, expires, ..)) = &waiting {
                    let s = ((expires - now).max(0) as f64 / 1000.0).ceil() as i64;
                    body.push(
                        div()
                            .flex()
                            .items_center()
                            .gap(px(8.0))
                            .child(state_dot(Dot::Hollow, cx))
                            .child(sans(12.0, W4, t.ink(t.t3)).child(format!("Waiting for your phone · expires {}:{:02}", s / 60, s % 60)))
                            .into_any_element(),
                    );
                }
            }
        }
        let host = waiting.as_ref().filter(|_| !matches!(state, Some(PairingState::Paired(_)))).map(|(_, _, host, name)| format!("This computer · {name} · {host}"));
        let hints = if matches!(state, Some(PairingState::Paired(_))) { "Done ↵ · Rename F2" } else { "New code Ctrl R · Back Esc" };
        let host = host.map(|h| sans(12.0, W4, t.ink(t.t3)).child(h));
        let column = div().flex().flex_col();
        let content = if vertical {
            div()
                .id("pair-column")
                .size_full()
                .overflow_y_scroll()
                .child(
                    column
                        .px(px(20.0))
                        .pt(px(16.0))
                        .pb(px(8.0))
                        .child(div().flex().justify_center().child(tile))
                        .child(div().h(px(16.0)))
                        .children(body)
                        .when_some(host, |d, h| d.child(h.mt(px(12.0)))),
                )
                .into_any_element()
        } else {
            div()
                .id("pair-view")
                .size_full()
                .overflow_x_scroll()
                .child(
                    div()
                        .h_full()
                        .px(px(20.0))
                        .pt(px(16.0))
                        .pb(px(8.0))
                        .flex()
                        .items_start()
                        .gap(px(32.0))
                        .child(tile)
                        .child(column.w(px(360.0)).flex_none().children(body))
                        .when_some(host, |d, h| d.child(h.w(px(300.0)).flex_none())),
                )
                .into_any_element()
        };
        div()
            .size_full()
            .flex()
            .flex_col()
            .child(div().flex_1().min_h_0().child(content))
            .child(sans(12.0, W4, t.ink(t.t3)).px(px(20.0)).pb(px(10.0)).child(hints))
            .into_any_element()
    }

    // ── The caption ──

    /// The footer's sync caption: first match wins. A dot, the text (opens Devices) and a link
    /// (Pair, Retry or Details).
    pub(super) fn render_caption(&mut self, cx: &mut Context<Self>) -> AnyElement {
        let t = theme(cx).clone();
        let now = now_ms();
        enum Link {
            Pair,
            Retry,
            Details,
        }
        let paused = self.incognito.is_active();
        let (dot, text, warn, link): (Dot, String, bool, Option<Link>) = match self.sync.as_ref() {
            None => (Dot::Hollow, "No phone paired ·".into(), false, None),
            Some(sync) => {
                let phones = sync.phones();
                let mut connected: Vec<&PhoneStatus> = phones.iter().filter(|p| p.connected).collect();
                connected.sort_by_key(|p| std::cmp::Reverse(p.last_activity.unwrap_or(0)));
                let failure = phones.iter().find_map(|p| {
                    let name = p.device.label();
                    if p.not_responding {
                        return Some((format!("{name} isn’t responding · {} waiting", clips(p.waiting)), Link::Retry));
                    }
                    p.problem.as_ref().map(|problem| {
                        let why = problem.trim_start_matches("Refused:").trim().replacen(&format!("{name}'s "), "its ", 1);
                        (format!("{name} was refused · {why}"), Link::Details)
                    })
                });
                if paused {
                    let text = match connected.first() {
                        Some(p) => format!("Capture paused · {} connected", p.device.label()),
                        None => "Capture paused".into(),
                    };
                    (Dot::Warn, text, true, None)
                } else if matches!(sync.pairing(), Some(PairingState::Waiting { expires_at, .. }) if now <= *expires_at) {
                    (Dot::Hollow, "Waiting for a phone to pair".into(), false, None)
                } else if let Some((text, link)) = failure {
                    (Dot::Warn, text, true, Some(link))
                } else if sync.port_in_use && !phones.is_empty() {
                    (Dot::Warn, format!("Can’t reach your phone · port {} is in use by another program", sync.port), true, Some(Link::Retry))
                } else if let Some(first) = connected.first() {
                    let others = connected.len() - 1;
                    let when = first.last_activity.map_or("just now".into(), |ms| ago(ms, now));
                    (Dot::Ok, format!("{}{} · synced {when}", first.device.label(), if others > 0 { format!(" + {others}") } else { String::new() }), false, None)
                } else if let Some(latest) = phones.iter().max_by_key(|p| p.device.last_seen) {
                    let mut text = format!("{} offline", latest.device.label());
                    if latest.device.last_seen > 0 {
                        text.push_str(&format!(" · last seen {}", ago(latest.device.last_seen, now)));
                    }
                    if latest.waiting > 0 {
                        text.push_str(&format!(" · {} waiting", clips(latest.waiting)));
                    }
                    (Dot::Hollow, text, false, None)
                } else {
                    (Dot::Hollow, "No phone paired ·".into(), false, Some(Link::Pair))
                }
            }
        };
        let none = link.as_ref().is_some_and(|l| matches!(l, Link::Pair));
        let link_el = link.map(|l| {
            let (label, f): (&str, Box<dyn Fn(&ClickEvent, &mut Window, &mut App)>) = match l {
                Link::Pair => ("Pair", Box::new(cx.listener(|p, _: &ClickEvent, w, cx| p.open_pair(w, cx)))),
                Link::Retry => (
                    "Retry",
                    Box::new(cx.listener(|p, _: &ClickEvent, _, cx| {
                        let msg = p.sync.as_mut().and_then(|s| s.retry(now_ms()));
                        if let Some(m) = msg {
                            p.show_toast(&m, false, cx);
                        }
                        cx.notify();
                    })),
                ),
                Link::Details => ("Details", Box::new(cx.listener(|p, _: &ClickEvent, w, cx| p.open_devices(w, cx)))),
            };
            text_btn("caption-link", label, "", 22.0, Some(f), cx)
        });
        div()
            .flex()
            .items_center()
            .min_w_0()
            .child(state_dot(dot, cx))
            .child(div().w(px(8.0)))
            .child(
                div()
                    .id("sync-caption")
                    .min_w_0()
                    .when(!none && self.sync.is_some(), |d| d.cursor_pointer().on_click(cx.listener(|p, _: &ClickEvent, w, cx| p.open_devices(w, cx))))
                    .child(sans(12.0, W4, if warn { t.warnt } else { t.ink(t.t3) }).truncate().child(text)),
            )
            .when_some(link_el, |d, l| d.child(div().w(px(4.0))).child(l))
            .into_any_element()
    }

    fn open_devices(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        self.open_settings(window, cx);
        self.update_settings(|s| s.ui_settings_section = "devices".into(), cx);
    }

    // ── Settings › Devices ──

    fn start_phone_rename(&mut self, device_id: &str, window: &mut Window, cx: &mut Context<Self>) {
        let Some(label) = self.sync.as_ref().and_then(|s| s.phones().into_iter().find(|p| p.device.device_id == device_id)).map(|p| p.device.label()) else {
            return;
        };
        let input = cx.new(|cx| InputState::new(window, cx).default_value(label));
        cx.subscribe_in(&input, window, |p: &mut Panel, _, ev: &InputEvent, w, cx| match ev {
            InputEvent::PressEnter { .. } | InputEvent::Blur => p.save_phone_rename(w, cx),
            _ => {}
        })
        .detach();
        input.update(cx, |s, cx| {
            s.focus(window, cx);
            s.select_all(window, cx);
        });
        let d = &mut self.devices_ui;
        d.selected = Some(device_id.into());
        d.renaming = Some(device_id.into());
        d.name_input = Some(input);
        d.confirming = None;
        cx.notify();
    }

    fn save_phone_rename(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let d = &mut self.devices_ui;
        let (Some(id), Some(input)) = (d.renaming.take(), d.name_input.take()) else { return };
        let name = input.read(cx).value().to_string();
        if let Some(s) = self.sync.as_mut() {
            s.rename(&id, &name); // blank clears: the phone's own name shows
        }
        window.focus(&self.focus, cx);
        cx.notify();
    }

    /// Esc, F2 and Del in Devices: true when handled.
    pub(super) fn devices_key(&mut self, key: &str, window: &mut Window, cx: &mut Context<Self>) -> bool {
        let d = &mut self.devices_ui;
        if key == "escape" {
            if d.renaming.take().is_some() {
                d.name_input = None;
                window.focus(&self.focus, cx);
                cx.notify();
                return true;
            }
            if d.confirming.take().is_some() {
                cx.notify();
                return true;
            }
            return false;
        }
        if d.renaming.is_some() {
            return false;
        }
        let first = self.sync.as_ref().and_then(|s| s.phones().first().map(|p| p.device.device_id.clone()));
        let Some(id) = self.devices_ui.selected.clone().or(first) else { return false };
        match key {
            "delete" | "enter" if self.devices_ui.confirming.is_some() => {
                let id = self.devices_ui.confirming.take().unwrap();
                if let Some(s) = self.sync.as_mut() {
                    s.unpair(&id, now_ms());
                }
                cx.notify();
            }
            "f2" => self.start_phone_rename(&id, window, cx),
            "delete" => {
                self.devices_ui.confirming = Some(id);
                cx.notify();
            }
            _ => return false,
        }
        true
    }

    pub(super) fn render_devices_settings(&mut self, t: &Theme, window: &mut Window, cx: &mut Context<Self>) -> AnyElement {
        let Some(sync) = self.sync.as_ref() else { return div().into_any_element() };
        let phones = sync.phones();
        let (port, port_in_use, address) = (sync.port, sync.port_in_use, sync.lan_address());
        let undiscoverable = sync.listening() && !sync.discoverable();
        let now = now_ms();
        let mut rows: Vec<AnyElement> = Vec::new();
        if phones.is_empty() {
            rows.push(sans(13.0, W4, t.ink(t.t3)).child("No phones paired yet").into_any_element());
        }
        for p in &phones {
            let d = &p.device;
            let id = d.device_id.clone();
            if self.devices_ui.confirming.as_deref() == Some(d.device_id.as_str()) {
                let unpair_id = id.clone();
                rows.push(
                    div()
                        .h(px(52.0))
                        .flex()
                        .items_center()
                        .gap(px(6.0))
                        .child(sans(13.0, W4, t.warnt).flex_1().child(format!("Unpair {}? It stops syncing until you pair it again.", d.label())))
                        .child(text_btn(
                            ElementId::Name(format!("keep-{id}").into()),
                            "Keep",
                            "Esc",
                            28.0,
                            Some(Box::new(cx.listener(|p, _: &ClickEvent, _, cx| {
                                p.devices_ui.confirming = None;
                                cx.notify();
                            }))),
                            cx,
                        ))
                        .child(primary_btn(
                            ElementId::Name(format!("unpair-{id}").into()),
                            "Unpair",
                            "Del ↵",
                            28.0,
                            None,
                            cx.listener(move |p, _: &ClickEvent, _, cx| {
                                p.devices_ui.confirming = None;
                                if let Some(s) = p.sync.as_mut() {
                                    s.unpair(&unpair_id, now_ms());
                                }
                                cx.notify();
                            }),
                            cx,
                        ))
                        .into_any_element(),
                );
                continue;
            }
            let (dot, state, warn) = if let Some(problem) = &p.problem {
                (Dot::Warn, problem.clone(), true)
            } else if p.not_responding {
                (Dot::Warn, "Not responding".into(), true)
            } else if p.connected {
                (Dot::Ok, "Connected".into(), false)
            } else if p.waiting > 0 {
                (Dot::Hollow, format!("{} waiting", clips(p.waiting)), true)
            } else if d.last_seen == 0 {
                (Dot::Hollow, "Offline".into(), false)
            } else {
                (Dot::Hollow, format!("Offline · last seen {}", relative_time(d.last_seen, now).to_lowercase()), false)
            };
            let selected = self.devices_ui.selected.as_deref() == Some(d.device_id.as_str());
            let name: AnyElement = match (&self.devices_ui.renaming, &self.devices_ui.name_input) {
                (Some(r), Some(input)) if *r == d.device_id => {
                    div().h(px(24.0)).text_size(px(14.0)).text_color(t.fg).child(crate::ui::field(input, 14.0)).into_any_element()
                }
                _ => sans(14.0, W5, t.fg).truncate().child(d.label()).into_any_element(),
            };
            let (sel_id, rename_id, del_id) = (id.clone(), id.clone(), id.clone());
            rows.push(
                div()
                    .id(ElementId::Name(format!("device-{id}").into()))
                    .h(px(52.0))
                    .px(px(6.0))
                    .flex()
                    .items_center()
                    .rounded(px(4.0))
                    .when(selected, |e| e.bg(t.ink(0.05)))
                    .on_click(cx.listener(move |p, _: &ClickEvent, _, cx| {
                        p.devices_ui.selected = Some(sel_id.clone());
                        cx.notify();
                    }))
                    .child(state_dot(dot, cx))
                    .child(div().w(px(10.0)))
                    .child(div().flex_1().min_w_0().flex().flex_col().child(name).child(sans(12.0, W4, t.ink(t.t3)).truncate().child(phone_details(d))))
                    .child(div().w(px(10.0)))
                    .child(sans(12.0, W4, if warn { t.warnt } else { t.ink(t.t3) }).max_w(px(220.0)).truncate().child(state))
                    .child(text_btn(
                        ElementId::Name(format!("rename-{id}").into()),
                        "Rename",
                        "F2",
                        28.0,
                        Some(Box::new(cx.listener(move |p, _: &ClickEvent, w, cx| p.start_phone_rename(&rename_id, w, cx)))),
                        cx,
                    ))
                    .child(text_btn(
                        ElementId::Name(format!("forget-{id}").into()),
                        "Unpair",
                        "Del",
                        28.0,
                        Some(Box::new(cx.listener(move |p, _: &ClickEvent, _, cx| {
                            p.devices_ui.confirming = Some(del_id.clone());
                            cx.notify();
                        }))),
                        cx,
                    ))
                    .into_any_element(),
            );
        }
        let _ = window;
        let mut pair = vec![
            // Its own width, not the column's.
            div().flex().child(primary_btn(
                "devices-pair",
                if phones.is_empty() { "Pair a phone" } else { "Pair another phone" },
                "",
                28.0,
                None,
                cx.listener(|p, _: &ClickEvent, w, cx| {
                    p.close_settings(w, cx);
                    p.open_pair(w, cx);
                }),
                cx,
            ))
            .into_any_element(),
            div().h(px(8.0)).into_any_element(),
        ];
        if let Some(a) = address {
            pair.push(sans(12.0, W4, t.ink(t.t3)).child(format!("Phones reach this computer at {a}, port {port}")).into_any_element());
        }
        if port_in_use {
            pair.push(sans(12.0, W4, t.warnt).child(format!("Port {port} is in use by another program: phones can’t connect")).into_any_element());
        }
        if undiscoverable {
            pair.push(
                sans(12.0, W4, t.ink(t.t3))
                    .child("Network discovery is off. If this computer’s address changes, pair again.")
                    .into_any_element(),
            );
        }
        groups(vec![group("Phones", 640.0, rows, t), group("Pair", 300.0, pair, t)]).into_any_element()
    }
}
