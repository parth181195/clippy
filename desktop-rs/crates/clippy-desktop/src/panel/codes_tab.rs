//! The Codes tab: a note bar, then a row of code cards refreshed every second, or the empty
//! state; its footer; its keys; and the Add a code screen. Port of 0.5's `codes/codes_view.dart`,
//! `code_card.dart`, `codes_controller.dart` and `add_code_view.dart`. A pasted or copied code is
//! Clippy's own clipboard write, never a clip, and the clipboard clears 30 s later if it still
//! holds it.

use std::rc::Rc;

use clippy_core::codes::{self, Cipher, CodeEntry, CodeInput, CodeNow};
use clippy_core::otp::{OtpAlgorithm, OtpKind, OtpParams, generate, group_code, is_valid_base32, norm_secret};
use clippy_core::otpauth::parse_otpauth;
use gpui_kit::{Rgba, rgb};

use super::*;
use super::layouts::Layout;
use crate::controls::{OnClick, segmented, text_input};
use crate::ui::{MONO, glyph_filled, mono};

pub const CARD_W: f32 = 248.0;
pub const CARD_H: f32 = 232.0;

const TILES: [u32; 8] = [0x3B6FD8, 0x7A3B7E, 0x55557A, 0x8A4FD8, 0x2E9C82, 0x4F7EB0, 0xB0644F, 0x4F9EB0];

/// An issuer's monogram colour, from its name.
pub(super) fn issuer_colour(issuer: &str) -> Rgba {
    let mut h: u32 = 0;
    for ch in issuer.to_lowercase().chars() {
        // Dart's runes are code points; its & 0x7fffffff keeps h positive.
        h = (h.wrapping_mul(31).wrapping_add(ch as u32)) & 0x7fff_ffff;
    }
    rgb(TILES[h as usize % TILES.len()])
}

/// The Codes tab's own state.
#[derive(Default)]
pub(super) struct CodesUi {
    selected: Option<i64>,
    /// Ctrl M flips Mask codes for the session.
    flip_mask: bool,
    /// A card's "Pasted" or "Copied" line, for 8 s: (text, until ms).
    status: HashMap<i64, (String, i64)>,
    /// When the copied code leaves the clipboard (ms), while it's armed.
    clear_at: Option<i64>,
    revealed_for: Option<i64>,
    /// Codes is on screen; it opening asks a locked keyring for its key.
    pub(super) open: bool,
    pub(super) scroll: ScrollHandle,
    add: Option<AddForm>,
    /// Esc from Add, Import or Manage goes back to Settings (opened there).
    pub(super) from_settings: bool,
    pub(super) import: super::codes_import::ImportUi,
    pub(super) manage: super::codes_manage::ManageUi,
}

#[derive(Default)]
struct AddForm {
    link: Option<Entity<InputState>>,
    issuer: Option<Entity<InputState>>,
    account: Option<Entity<InputState>>,
    secret: Option<Entity<InputState>>,
    kind: Option<OtpKind>,
    digits: u32,
    period: u32,
    algorithm: Option<OtpAlgorithm>,
    error: Option<String>,
}

/// A code's row in the docked column: full width, this high.
const ROW_H: f32 = 104.0;

/// Where to scroll so item `i` shows: 0.5's sums, for cards across and rows down.
fn reveal_offset(i: usize, extent: f32, offset: f32, view: f32) -> f32 {
    let start = i as f32 * (extent + 12.0);
    let end = start + extent + 32.0;
    if start < offset {
        start
    } else if end > offset + view {
        end - view
    } else {
        offset
    }
}

impl Panel {
    pub(super) fn cipher(&self) -> Option<Rc<dyn Cipher>> {
        self.cipher.clone()
    }

    fn codes_available(&self) -> bool {
        self.cipher.as_ref().is_some_and(|c| c.available())
    }

    fn codes_locked(&self) -> bool {
        self.cipher.as_ref().is_some_and(|c| c.locked())
    }

    fn codes_problem(&self) -> String {
        self.cipher.as_ref().map_or("Codes aren’t available on this computer.".into(), |c| c.problem())
    }

    /// The codes the search matches: issuer, account and tags.
    fn visible_codes(&self) -> Vec<CodeEntry> {
        let all = codes::list(&self.db.lock().unwrap()).unwrap_or_default();
        let q = self.query.trim().to_lowercase();
        if q.is_empty() {
            return all;
        }
        all.into_iter()
            .filter(|c| c.issuer.to_lowercase().contains(&q) || c.account.to_lowercase().contains(&q) || c.tags.iter().any(|t| t.to_lowercase().contains(&q)))
            .collect()
    }

    fn selected_code(&self, visible: &[CodeEntry]) -> Option<CodeEntry> {
        visible.iter().find(|c| Some(c.id) == self.codes_ui.selected).or(visible.first()).cloned()
    }

    fn masking(&self) -> bool {
        (self.settings.codes_mask != self.codes_ui.flip_mask) || self.sharing
    }

    fn say(&mut self, id: i64, text: String) {
        self.codes_ui.status.insert(id, (text, now_ms() + 8000));
    }

    /// Enter, or a click on a card: the code into the app below.
    fn paste_code(&mut self, id: i64, cx: &mut Context<Self>) {
        let Some(cipher) = self.cipher() else { return };
        let code = codes::code_for(&self.db.lock().unwrap(), cipher.as_ref(), id, now_ms());
        let Some(code) = code else { return };
        self.codes_ui.selected = Some(id);
        self.say(id, "Pasted · not saved to history".into());
        // Never a clip: the watcher skips this write.
        self.control.ignore_text(&code);
        self.paste_text(code.clone(), false, cx);
        self.arm_clear(code, cx);
    }

    /// Ctrl C.
    fn copy_code(&mut self, id: i64, cx: &mut Context<Self>) {
        let Some(cipher) = self.cipher() else { return };
        let code = codes::code_for(&self.db.lock().unwrap(), cipher.as_ref(), id, now_ms());
        let Some(code) = code else { return };
        self.control.ignore_text(&code);
        let _ = clippy_platform::write_text(&code);
        self.say(id, "Copied · not saved to history".into());
        self.arm_clear(code, cx);
        cx.notify();
    }

    /// 30 s later the clipboard is wiped, only if it still holds the code.
    fn arm_clear(&mut self, code: String, cx: &mut Context<Self>) {
        if !self.settings.codes_clear_clipboard {
            self.codes_ui.clear_at = None;
            return;
        }
        let at = now_ms() + 30_000;
        self.codes_ui.clear_at = Some(at);
        cx.spawn(async move |this, cx| {
            cx.background_executor().timer(Duration::from_secs(30)).await;
            let _ = this.update(cx, |p, cx| {
                if p.codes_ui.clear_at != Some(at) {
                    return; // a newer code took over
                }
                p.codes_ui.clear_at = None;
                if clippy_platform::read_text().as_deref() == Some(code.as_str()) {
                    p.control.ignore_text("");
                    let _ = clippy_platform::write_text("");
                }
                cx.notify();
            });
        })
        .detach();
    }

    fn move_code(&mut self, delta: isize, cx: &mut Context<Self>) {
        let v = self.visible_codes();
        if v.is_empty() {
            return;
        }
        let i = self.selected_code(&v).and_then(|s| v.iter().position(|c| c.id == s.id)).unwrap_or(0) as isize;
        self.codes_ui.selected = Some(v[(i + delta).rem_euclid(v.len() as isize) as usize].id);
        cx.notify();
    }

    /// The open-codes hotkey: the panel, straight into Codes.
    pub fn show_codes(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        if self.cipher.is_none() {
            return;
        }
        // Straight to the codes, whatever was open.
        self.overlay = None;
        self.view = View::List;
        self.set_query("", window, cx);
        self.tab = Tab::Codes;
        #[cfg(target_os = "linux")]
        clippy_platform::log("[codes] open");
        self.show(window, cx);
    }

    pub(super) fn open_codes_screen(&mut self, view: View, from_settings: bool, window: &mut Window, cx: &mut Context<Self>) {
        if view != View::CodesManage && !self.codes_available() {
            return self.show_toast(&self.codes_problem(), true, cx);
        }
        self.overlay = None;
        self.codes_ui.from_settings = from_settings;
        self.codes_ui.add = None;
        self.codes_ui.import = Default::default();
        self.codes_ui.manage = Default::default();
        self.view = view;
        window.focus(&self.focus, cx);
        cx.notify();
    }

    pub(super) fn close_codes_screen(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        self.codes_ui.add = None;
        if self.codes_ui.from_settings {
            self.codes_ui.from_settings = false;
            self.open_settings(window, cx);
        } else {
            self.view = View::List;
            self.search.update(cx, |s, cx| s.focus(window, cx));
            cx.notify();
        }
    }

    /// `--codes-probe <dir>` (0.5's tool/it/codes.sh, in the isolated session only): imports
    /// ente-plain.txt, decrypts ente-encrypted.json with password.txt and pastes the first code, as
    /// Enter would. Says how many, never a secret or a code.
    #[cfg(target_os = "linux")]
    pub fn codes_probe(&mut self, dir: &std::path::Path, cx: &mut Context<Self>) {
        use clippy_core::codes::parse_ente_plain;
        use clippy_platform::log;
        let read = |name: &str| std::fs::read_to_string(dir.join(name)).unwrap_or_default();
        let Some(cipher) = self.cipher().filter(|c| c.available()) else { return log("[probe] keyring none") };
        log("[probe] keyring gnome_libsecret");
        let plain = parse_ente_plain(&read("ente-plain.txt"));
        let n = codes::import_all(&self.db.lock().unwrap(), cipher.as_ref(), &plain.items, now_ms()).unwrap_or(0);
        log(&format!("[probe] imported {n} of {}", plain.items.len()));
        match clippy_core::ente::decrypt_ente_export(&read("ente-encrypted.json"), read("password.txt").trim()) {
            Ok(text) => log(&format!("[probe] decrypted {}", parse_ente_plain(&text).items.len())),
            Err(_) => log("[probe] decrypt failed"),
        }
        self.tab = Tab::Codes;
        if let Some(first) = self.visible_codes().first() {
            self.paste_code(first.id, cx);
        }
        log("[probe] pasted");
    }

    /// `--upgrade-probe <dir>` (0.5's tool/it/upgrade.sh, in the isolated session only): what this
    /// makes of a v0.4.2 profile of throwaway secrets, to `<dir>/flutter.json`; then it adds the
    /// code in `<dir>/add.json` for v0.4.2 to read back.
    #[cfg(target_os = "linux")]
    pub fn upgrade_probe(&mut self, dir: &std::path::Path) {
        use serde_json::{Value, json};
        let Some(cipher) = self.cipher() else { return };
        let db = self.db.lock().unwrap();
        let count = |of: &str| db.conn().query_row(&format!("SELECT count(*) FROM clips WHERE {of}"), [], |r| r.get::<_, i64>(0)).unwrap_or(-1);
        let at = now_ms();
        let issuers: std::collections::HashMap<i64, String> = codes::list(&db).unwrap_or_default().into_iter().map(|e| (e.id, e.issuer)).collect();
        let codes_now: Vec<Value> = codes::now(&db, cipher.as_ref(), at, false)
            .unwrap_or_default()
            .iter()
            .map(|c| json!({ "issuer": issuers.get(&c.id), "code": c.code, "broken": c.broken }))
            .collect();
        let paired: Vec<String> = clippy_sync::store::paired_devices(&db).into_iter().map(|d| d.device_id).collect();
        let out = json!({
            "keyring": if cipher.available() { "gnome_libsecret" } else { "none" },
            "clips": count("1"), "favourites": count("is_favorite"), "pinned": count("is_pinned"), "images": count("content_type = 'image'"),
            "at": at, "codes": codes_now, "paired": paired,
        });
        let _ = std::fs::write(dir.join("flutter.json"), out.to_string());
        let add: Value = std::fs::read_to_string(dir.join("add.json")).ok().and_then(|t| serde_json::from_str(&t).ok()).unwrap_or_default();
        let field = |k: &str| add[k].as_str().unwrap_or_default().to_string();
        let params =
            OtpParams { secret: field("secret"), kind: OtpKind::Totp, algorithm: OtpAlgorithm::Sha1, digits: 6, period: 30, counter: 0 };
        let r = codes::add(&db, cipher.as_ref(), &CodeInput { issuer: field("issuer"), account: field("account"), params }, at);
        clippy_platform::log(&format!("[probe] added a code: {}", r.err().unwrap_or_else(|| "ok".into())));
        clippy_platform::log("[probe] done");
    }

    /// Keys while the Codes tab is open: the arrows, Enter, Ctrl C, Ctrl Shift P, Ctrl N and
    /// Ctrl M act on codes; Ctrl Shift A / O / E open Add, Import and Manage. `None` lets the
    /// rest through (typing searches, Esc, Alt).
    pub(super) fn codes_key(&mut self, ev: &KeyDownEvent, window: &mut Window, cx: &mut Context<Self>) -> Option<bool> {
        let ks = &ev.keystroke;
        let (ctrl, shift, alt) = (ks.modifiers.control, ks.modifiers.shift, ks.modifiers.alt);
        let v = self.visible_codes();
        let sel = self.selected_code(&v);
        match ks.key.as_str() {
            "left" | "up" if !ctrl && !alt => self.move_code(-1, cx),
            "right" | "down" if !ctrl && !alt => self.move_code(1, cx),
            "enter" if !ev.is_held => {
                if let Some(c) = sel {
                    self.paste_code(c.id, cx);
                }
            }
            // Text selected in the search is copied before the key gets here.
            "c" if ctrl && !shift => {
                if let Some(c) = sel {
                    self.copy_code(c.id, cx);
                }
            }
            "p" if ctrl && shift => {
                if let Some(c) = sel {
                    let _ = codes::set_pinned(&self.db.lock().unwrap(), c.id, !c.pinned);
                    cx.notify();
                }
            }
            "n" if ctrl && !shift => {
                if let Some(c) = sel.filter(|c| c.kind == OtpKind::Hotp) {
                    let _ = codes::hotp_next(&self.db.lock().unwrap(), c.id);
                    cx.notify();
                }
            }
            "m" if ctrl && !shift => {
                self.codes_ui.flip_mask = !self.codes_ui.flip_mask;
                cx.notify();
            }
            "a" if ctrl && shift => self.open_codes_screen(View::CodesAdd, false, window, cx),
            "o" if ctrl && shift => self.open_codes_screen(View::CodesImport, false, window, cx),
            "e" if ctrl && shift => {
                if !v.is_empty() || codes::count(&self.db.lock().unwrap()).unwrap_or(0) > 0 {
                    self.open_codes_screen(View::CodesManage, false, window, cx)
                }
            }
            // Clip keys don't act on codes.
            "s" | "e" | "o" | "k" | "u" | "p" if ctrl => {}
            "delete" | "space" => return None,
            _ => return None,
        }
        Some(true)
    }

    // ── Rendering ──

    /// `wide`: docked, a full-width row with the code on the right and the bar along the bottom.
    #[allow(clippy::too_many_arguments)]
    fn code_card(&self, e: &CodeEntry, now: Option<&CodeNow>, selected: bool, masked: bool, status: Option<&str>, wide: bool, t: &Theme, cx: &mut Context<Self>) -> AnyElement {
        let ink = if selected { t.stagefg } else { t.fg };
        let soft = if selected { alpha(t.stagefg, 0.62) } else { t.ink(t.t3) };
        let left = now.map_or(0, |n| n.remaining);
        let urgent = e.kind != OtpKind::Hotp && left > 0 && left <= 5;
        let hide = masked && !selected;
        // Whose it is; the code itself isn't given out this way.
        let spoken = format!("{} {}", e.issuer, e.account).trim_end().to_string();
        let broken_text = if self.codes_available() {
            "Needs re-import"
        } else if cfg!(windows) {
            "Can’t unlock"
        } else if self.codes_locked() {
            "Keyring locked"
        } else {
            "No keyring"
        };
        let code: AnyElement = match now {
            // 0.5 spaces the digits by a pixel, and GPUI's text has no letter spacing. A digit's own box is
            // already rounded up to a whole pixel, which is all the space 34 px needs.
            Some(n) if !n.broken => mono(if wide { 28.0 } else { 34.0 }, W6, ink)
                .line_height(px(if wide { 34.0 } else { 40.0 }))
                .whitespace_nowrap()
                .flex()
                .gap(px(if wide { 0.57 } else { 0.0 }))
                .pr(px(1.0))
                .children(
                    if hide { group_code(&"•".repeat(e.digits as usize)) } else { group_code(n.code.as_deref().unwrap_or("")) }
                        .chars()
                        .map(String::from),
                )
                .into_any_element(),
            _ => sans(15.0, W5, t.warnt).child(broken_text).into_any_element(),
        };
        let monogram = div()
            .size(px(28.0))
            .flex_none()
            .flex()
            .items_center()
            .justify_center()
            .rounded(px(6.0))
            .bg(issuer_colour(&e.issuer))
            .child(sans(15.0, W6, rgb(0xFFFFFF)).child(crate::card::initial(&e.issuer)));
        let names = div()
            .flex_1()
            .min_w_0()
            .flex()
            .flex_col()
            .child(sans(15.0, W6, ink).truncate().child(e.issuer.clone()))
            .when(!e.account.is_empty(), |d| d.child(sans(12.0, W4, soft).truncate().child(e.account.clone())));
        let totp = e.kind != OtpKind::Hotp && now.is_some_and(|n| !n.broken);
        let bar = div()
            .h(px(2.0))
            .w_full()
            .rounded(px(1.0))
            .bg(if selected { alpha(t.stagefg, 0.12) } else { t.ink(0.12) })
            .child(
                div()
                    .h_full()
                    .w(relative(left as f32 / e.period.max(1) as f32))
                    .bg(if urgent { t.warnt } else if selected { t.stagefg } else { t.ink(t.t2) }),
            );
        let id = e.id;
        let next_btn = |height: f32, cx: &mut Context<Self>| {
            text_btn(
                ("hotp-next", id as usize),
                "Next",
                "Ctrl N",
                height,
                Some(Box::new(cx.listener(move |p, _: &ClickEvent, _, cx| {
                    cx.stop_propagation();
                    let _ = codes::hotp_next(&p.db.lock().unwrap(), id);
                    cx.notify();
                }))),
                cx,
            )
        };
        if wide {
            let next = now.and_then(|n| n.next.clone());
            // The line under the names: seconds or the counter, then a hint, the status, the next
            // code or the tags.
            let aside = if hide {
                Some("Select to reveal".to_string())
            } else if let Some(s) = status {
                Some(s.to_string())
            } else if next.is_some() || e.tags.is_empty() {
                None
            } else {
                Some(e.tags.iter().take(2).cloned().collect::<Vec<_>>().join(" · "))
            };
            let right: Option<AnyElement> = match (aside, next) {
                (Some(a), _) => Some(sans(12.0, W4, if status.is_some() && !hide { ink } else { soft }).min_w_0().truncate().child(a).into_any_element()),
                (None, Some(n)) => Some(mono(13.0, W4, soft).whitespace_nowrap().child(format!("next {}", group_code(&n))).into_any_element()),
                _ => None,
            };
            return div()
                .id(("code", id as usize))
                .role(gpui_kit::Role::ListItem)
                .aria_label(spoken.clone())
                .aria_selected(selected)
                .w_full()
                .h(px(ROW_H))
                .flex_none()
                .px(px(14.0))
                .py(px(12.0))
                .rounded(px(8.0))
                .bg(if selected { t.stage } else { t.card })
                .border_1()
                .border_color(if selected { t.stage } else { t.ink(0.06) })
                .cursor_pointer()
                .flex()
                .flex_col()
                .on_click(cx.listener(move |p, _: &ClickEvent, _, cx| p.paste_code(id, cx)))
                .child(
                    div()
                        .flex()
                        .items_center()
                        .gap(px(10.0))
                        .child(monogram)
                        .child(names)
                        .when(e.pinned, |d| d.child(glyph_filled("pin", 12.0, soft)))
                        .child(div().flex_none().child(code)),
                )
                .child(div().flex_1())
                .child(
                    div()
                        .flex()
                        .items_center()
                        .gap(px(8.0))
                        .when(e.kind == OtpKind::Hotp, |d| d.child(sans(12.0, W4, soft).flex_none().child(format!("counter #{}", e.counter))))
                        .when(totp, |d| d.child(sans(12.0, W4, if urgent { t.warnt } else { soft }).flex_none().child(format!("{left}s"))))
                        .when(e.kind == OtpKind::Steam, |d| d.child(sans(11.0, W4, soft).flex_none().child("Steam")))
                        .child(div().flex_1())
                        .children(right)
                        .when(e.kind == OtpKind::Hotp && selected, |d| d.child(next_btn(22.0, cx))),
                )
                .when(totp, |d| d.child(div().h(px(8.0)).flex_none()).child(bar))
                .into_any_element();
        }
        let mut body = div()
            .id(("code", id as usize))
            .role(gpui_kit::Role::ListItem)
            .aria_label(spoken)
            .aria_selected(selected)
            .w(px(CARD_W))
            .h(px(CARD_H))
            .flex_none()
            .p(px(16.0))
            .rounded(px(8.0))
            .bg(if selected { t.stage } else { t.card })
            .border_1()
            .border_color(if selected { t.stage } else { t.ink(0.06) })
            .cursor_pointer()
            .flex()
            .flex_col()
            .on_click(cx.listener(move |p, _: &ClickEvent, _, cx| p.paste_code(id, cx)))
            .child(
                div()
                    .flex()
                    .items_center()
                    .child(monogram)
                    .child(div().w(px(10.0)))
                    .child(names)
                    .when(e.kind != OtpKind::Totp, |d| d.child(div().w(px(6.0))).child(sans(11.0, W4, soft).child(e.kind.label())))
                    .when(e.pinned, |d| d.child(div().w(px(6.0))).child(glyph_filled("pin", 12.0, soft))),
            )
            .child(div().h(px(18.0)))
            .child(code)
            .when(hide, |d| d.child(sans(12.0, W4, soft).child("Select to reveal")))
            .child(div().h(px(10.0)));
        if e.kind == OtpKind::Hotp {
            body = body.child(
                div()
                    .flex()
                    .items_center()
                    .child(sans(12.0, W4, soft).flex_1().child(format!("counter #{}", e.counter)))
                    .when(selected, |d| d.child(next_btn(28.0, cx))),
            );
        } else if totp {
            let next = now.and_then(|n| n.next.clone()).filter(|_| !hide);
            body = body.child(bar).child(div().h(px(6.0))).child(
                div()
                    .flex()
                    .items_center()
                    .child(sans(12.0, W4, if urgent { t.warnt } else { soft }).child(format!("{left}s")))
                    .child(div().flex_1())
                    .when_some(next, |d, n| d.child(mono(13.0, W4, soft).truncate().child(format!("next {}", group_code(&n))))),
            );
        }
        let foot = status.map(str::to_string).unwrap_or_else(|| e.tags.iter().take(2).cloned().collect::<Vec<_>>().join(" · "));
        body.child(div().flex_1())
            .child(sans(12.0, W4, if status.is_some() { ink } else { soft }).truncate().child(foot))
            .into_any_element()
    }

    pub(super) fn render_codes(&mut self, window: &mut Window, cx: &mut Context<Self>) -> AnyElement {
        let t = theme(cx).clone();
        let vertical = self.layout() == Layout::Vertical;
        let now = now_ms();
        self.codes_ui.status.retain(|_, (_, until)| *until > now);
        // One lock at a time: a guard held across visible_codes() would wait on itself.
        let total = codes::count(&self.db.lock().unwrap()).unwrap_or(0);
        let visible = self.visible_codes();
        let available = self.codes_available();
        let buttons = div()
            .flex()
            .items_center()
            .when(total > 0, |d| {
                d.child(text_btn(
                    "codes-manage",
                    "Manage",
                    "Ctrl Shift E",
                    24.0,
                    Some(Box::new(cx.listener(|p, _: &ClickEvent, w, cx| p.open_codes_screen(View::CodesManage, false, w, cx)))),
                    cx,
                ))
            })
            .when(available, |d| {
                d.child(text_btn(
                    "codes-import",
                    "Import",
                    "Ctrl Shift O",
                    24.0,
                    Some(Box::new(cx.listener(|p, _: &ClickEvent, w, cx| p.open_codes_screen(View::CodesImport, false, w, cx)))),
                    cx,
                ))
            });
        const ABOUT: &str = "Generated on this computer · never saved to history or sent to your phone";
        let sharing = self.sharing.then(|| {
            div()
                .flex()
                .items_center()
                .gap(px(8.0))
                .mr(px(12.0))
                .child(crate::ui::state_dot(crate::ui::Dot::Warn, cx))
                .child(sans(12.0, W4, t.warnt).child("Masked: screen sharing"))
        });
        let note = div().flex_none().border_b_1().border_color(t.ink(t.hl));
        // Docked, the note takes its own lines and the buttons go under it.
        let note = if vertical {
            note.pl(px(16.0))
                .pr(px(10.0))
                .pt(px(8.0))
                .pb(px(6.0))
                .flex()
                .flex_col()
                .child(sans(12.0, W4, t.ink(t.t3)).child(ABOUT))
                .child(div().h(px(4.0)))
                .child(div().flex().items_center().children(sharing).child(div().flex_1()).child(buttons))
        } else {
            note.h(px(32.0))
                .px(px(16.0))
                .flex()
                .items_center()
                .children(sharing)
                .child(sans(12.0, W4, t.ink(t.t3)).flex_1().min_w_0().truncate().child(ABOUT))
                .child(buttons)
        };
        let body: AnyElement = if total == 0 {
            let (title, text) = if available {
                ("No two-factor codes yet".to_string(), "Import them from Ente Auth, or add one with its secret or an otpauth:// link.".to_string())
            } else {
                let why = if cfg!(windows) {
                    "Clippy keeps two-factor secrets encrypted with a key only your Windows account can unlock."
                } else if self.codes_locked() {
                    "Clippy keeps two-factor secrets encrypted with your keyring, which is locked or waiting for your OK."
                } else {
                    "Clippy keeps two-factor secrets encrypted with your GNOME keyring, and none is running."
                };
                (self.codes_problem(), why.to_string())
            };
            div()
                .size_full()
                .flex()
                .flex_col()
                .items_center()
                .justify_center()
                .px(px(24.0))
                .child(sans(18.0, W6, t.fg).child(title))
                .child(div().h(px(8.0)))
                .child(sans(14.0, W4, t.ink(t.t2)).max_w(px(520.0)).text_center().line_height(px(21.0)).child(text))
                .when(available, |d| {
                    d.child(div().h(px(12.0))).child(
                        div()
                            .flex()
                            .gap(px(6.0))
                            .child(primary_btn(
                                "codes-empty-import",
                                "Import from Ente Auth",
                                "Ctrl Shift O",
                                30.0,
                                None,
                                cx.listener(|p, _: &ClickEvent, w, cx| p.open_codes_screen(View::CodesImport, false, w, cx)),
                                cx,
                            ))
                            .child(text_btn(
                                "codes-empty-add",
                                "Add manually",
                                "Ctrl Shift A",
                                30.0,
                                Some(Box::new(cx.listener(|p, _: &ClickEvent, w, cx| p.open_codes_screen(View::CodesAdd, false, w, cx)))),
                                cx,
                            )),
                    )
                })
                .into_any_element()
        } else if visible.is_empty() {
            div()
                .size_full()
                .flex()
                .items_center()
                .justify_center()
                .child(sans(14.0, W4, t.ink(t.t2)).child(format!("No codes match “{}”", self.query)))
                .into_any_element()
        } else {
            let cipher = self.cipher();
            let nows: HashMap<i64, CodeNow> = cipher
                .map(|c| codes::now(&self.db.lock().unwrap(), c.as_ref(), now, self.settings.codes_show_next).unwrap_or_default())
                .unwrap_or_default()
                .into_iter()
                .map(|n| (n.id, n))
                .collect();
            let sel = self.selected_code(&visible).map(|c| c.id);
            // Docked since it was last drawn, or not any more: the other way's offset goes.
            let o = self.codes_ui.scroll.offset();
            if f32::from(if vertical { o.x } else { o.y }) != 0.0 {
                self.codes_ui.scroll.set_offset(point(px(0.0), px(0.0)));
                self.codes_ui.revealed_for = None;
            }
            // Moves only when the selection does, like the clips strip.
            if sel != self.codes_ui.revealed_for
                && let Some(i) = visible.iter().position(|c| Some(c.id) == sel)
            {
                let o = self.codes_ui.scroll.offset();
                let at = if vertical {
                    // As drawn last; before that, the panel less its header, note and footer.
                    let drawn = f32::from(self.codes_ui.scroll.bounds().size.height);
                    let view = if drawn > 0.0 { drawn } else { f32::from(window.viewport_size().height) - 150.0 };
                    let to = reveal_offset(i, ROW_H, -f32::from(o.y), view);
                    point(px(0.0), px(-to))
                } else {
                    let to = reveal_offset(i, CARD_W, -f32::from(o.x), f32::from(window.viewport_size().width));
                    point(px(-to), px(0.0))
                };
                self.codes_ui.scroll.set_offset(at);
                self.codes_ui.revealed_for = sel;
            }
            let masked = self.masking();
            let cards: Vec<AnyElement> = visible
                .iter()
                .map(|e| {
                    let status = self.codes_ui.status.get(&e.id).map(|(s, _)| s.clone());
                    self.code_card(e, nows.get(&e.id), Some(e.id) == sel, masked, status.as_deref(), vertical, &t, cx)
                })
                .collect();
            let extent = visible.len() as f32 * (CARD_W + 12.0) + 20.0;
            let max = (extent - f32::from(window.viewport_size().width)).max(0.0);
            let scroll = self.codes_ui.scroll.clone();
            if vertical {
                div()
                    .id("codes-column")
                    .size_full()
                    .flex()
                    .flex_col()
                    .gap(px(12.0))
                    .px(px(12.0))
                    .py(px(10.0))
                    .overflow_y_scroll()
                    .track_scroll(&self.codes_ui.scroll)
                    .children(cards)
                    .into_any_element()
            } else { div()
                .id("codes-strip")
                .size_full()
                .flex()
                .items_start()
                .gap(px(12.0))
                .px(px(16.0))
                .py(px(12.0))
                .overflow_x_scroll()
                .track_scroll(&self.codes_ui.scroll)
                .on_scroll(cx.listener(move |_p, ev: &ScrollEvent, window, cx| {
                    let d = ev.delta.pixel_delta(window.line_height());
                    if f32::from(d.x) == 0.0 && f32::from(d.y) != 0.0 {
                        let cur = scroll.offset();
                        scroll.set_offset(point(px((f32::from(cur.x) + f32::from(d.y) * 2.0).clamp(-max, 0.0)), cur.y));
                        cx.notify();
                    }
                }))
                .children(cards)
                .into_any_element()
            }
        };
        div().size_full().flex().flex_col().child(note).child(div().flex_1().min_h_0().child(body)).into_any_element()
    }

    /// The footer while Codes is open: "x of y codes", the auto-clear countdown, the keys.
    pub(super) fn render_codes_footer(&mut self, cx: &mut Context<Self>) -> AnyElement {
        let t = theme(cx).clone();
        let total = codes::count(&self.db.lock().unwrap()).unwrap_or(0);
        let visible = self.visible_codes();
        let mut text = format!("{} of {} codes", visible.len(), total);
        if let Some(at) = self.codes_ui.clear_at {
            text.push_str(&format!(" · Clipboard clears in {}s", ((at - now_ms()).max(0) as f64 / 1000.0).ceil() as i64));
        }
        div()
            .h(px(36.0))
            .flex_none()
            .flex()
            .items_center()
            .px(px(16.0))
            .border_t_1()
            .border_color(t.ink(t.hl))
            .child(sans(12.0, W4, t.ink(t.t3)).child(text))
            .child(div().flex_1())
            .when(!visible.is_empty(), |d| d.child(key_hint("Paste", "↵", true, cx)).child(div().w(px(20.0))).child(key_hint("Copy", "Ctrl C", false, cx)))
            .into_any_element()
    }

    // ── Add a code ──

    fn add_field(&mut self, which: fn(&mut AddForm) -> &mut Option<Entity<InputState>>, placeholder: &str, window: &mut Window, cx: &mut Context<Self>) -> Entity<InputState> {
        let form = self.codes_ui.add.get_or_insert_with(|| AddForm { digits: 6, period: 30, ..Default::default() });
        if let Some(e) = which(form) {
            return e.clone();
        }
        let placeholder = placeholder.to_string();
        let e = cx.new(|cx| {
            let mut s = InputState::new(window, cx);
            s.set_placeholder(placeholder, window, cx);
            s
        });
        cx.subscribe_in(&e, window, |p: &mut Panel, _, ev: &InputEvent, w, cx| match ev {
            InputEvent::PressEnter { .. } => p.add_code(w, cx),
            InputEvent::Change => {
                if let Some(f) = p.codes_ui.add.as_mut() {
                    f.error = None;
                }
                cx.notify();
            }
            _ => {}
        })
        .detach();
        *which(self.codes_ui.add.as_mut().unwrap()) = Some(e.clone());
        e
    }

    fn add_value(&self, which: fn(&AddForm) -> &Option<Entity<InputState>>, cx: &App) -> String {
        self.codes_ui.add.as_ref().and_then(|f| which(f).as_ref()).map_or(String::new(), |e| e.read(cx).value().to_string())
    }

    /// What the form would add: (params, issuer, account), or why not.
    fn add_draft(&self, cx: &App) -> Result<Option<(OtpParams, String, String)>, String> {
        let Some(f) = self.codes_ui.add.as_ref() else { return Ok(None) };
        let link = self.add_value(|f| &f.link, cx);
        if !link.trim().is_empty() {
            let p = parse_otpauth(&link)?;
            return Ok(Some((p.params, p.issuer, p.account)));
        }
        let secret = self.add_value(|f| &f.secret, cx);
        if secret.trim().is_empty() {
            return Ok(None);
        }
        if !is_valid_base32(&secret) {
            return Err("The secret isn’t valid base32.".into());
        }
        let kind = f.kind.unwrap_or(OtpKind::Totp);
        let steam = kind == OtpKind::Steam;
        let params = OtpParams {
            kind,
            secret: norm_secret(&secret),
            algorithm: f.algorithm.unwrap_or(OtpAlgorithm::Sha1),
            digits: if steam { 5 } else { f.digits },
            period: if steam { 30 } else { f.period },
            counter: 0,
        };
        Ok(Some((params, self.add_value(|f| &f.issuer, cx), self.add_value(|f| &f.account, cx))))
    }

    fn add_code(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let Some(cipher) = self.cipher().filter(|c| c.available()) else { return };
        let draft = self.add_draft(cx);
        let (params, issuer, account) = match draft {
            Ok(Some(d)) => d,
            Ok(None) => return self.set_add_error("Paste an otpauth:// link, or type in the secret.".into(), cx),
            Err(e) => return self.set_add_error(e, cx),
        };
        let link = self.add_value(|f| &f.link, cx);
        let added = {
            let db = self.db.lock().unwrap();
            if link.trim().is_empty() {
                codes::add(&db, cipher.as_ref(), &CodeInput { issuer, account, params }, now_ms())
            } else {
                codes::add_uri(&db, cipher.as_ref(), &link, now_ms())
            }
        };
        match added {
            Ok(id) => {
                self.codes_ui.selected = Some(id);
                let issuer = codes::list(&self.db.lock().unwrap()).unwrap_or_default().into_iter().find(|c| c.id == id).map(|c| c.issuer).unwrap_or_default();
                if !self.codes_ui.from_settings {
                    self.tab = Tab::Codes;
                }
                self.close_codes_screen(window, cx);
                self.show_toast(&format!("Added {issuer}"), false, cx);
            }
            Err(e) => self.set_add_error(e, cx),
        }
    }

    fn set_add_error(&mut self, e: String, cx: &mut Context<Self>) {
        if let Some(f) = self.codes_ui.add.as_mut() {
            f.error = Some(e);
        }
        cx.notify();
    }

    fn set_add<F: Fn(&mut AddForm) + 'static>(&self, f: F, cx: &mut Context<Self>) -> OnClick {
        Box::new(cx.listener(move |p, _: &ClickEvent, _, cx| {
            if let Some(form) = p.codes_ui.add.as_mut() {
                f(form);
                form.error = None;
            }
            cx.notify();
        }))
    }

    pub(super) fn render_add_code(&mut self, window: &mut Window, cx: &mut Context<Self>) -> AnyElement {
        let t = theme(cx).clone();
        let fresh = self.codes_ui.add.is_none();
        let link = self.add_field(|f| &mut f.link, "otpauth://totp/…", window, cx);
        let issuer = self.add_field(|f| &mut f.issuer, "Issuer", window, cx);
        let account = self.add_field(|f| &mut f.account, "Account", window, cx);
        let secret = self.add_field(|f| &mut f.secret, "Secret (base32)", window, cx);
        if fresh {
            link.update(cx, |s, cx| s.focus(window, cx));
        }
        let focused = |e: &Entity<InputState>, cx: &App| e.read(cx).focus_handle(cx).is_focused(window);
        let available = self.codes_available();
        let draft = self.add_draft(cx);
        let f = self.codes_ui.add.as_ref().unwrap();
        let (kind, digits, period, algorithm) = (f.kind.unwrap_or(OtpKind::Totp), f.digits, f.period, f.algorithm.unwrap_or(OtpAlgorithm::Sha1));
        let error = if !available { Some(self.codes_problem()) } else { f.error.clone().or_else(|| draft.clone().err()) };
        let label = |s: &str| div().h(px(22.0)).child(sans(12.0, W4, t.ink(t.t3)).child(s.to_string()));
        let kinds = [(OtpKind::Totp, "TOTP"), (OtpKind::Hotp, "HOTP"), (OtpKind::Steam, "Steam")]
            .into_iter()
            .map(|(k, l)| (l.to_string(), kind == k, self.set_add(move |f| f.kind = Some(k), cx)))
            .collect();
        let digit_opts = [6u32, 7, 8].into_iter().map(|d| (d.to_string(), digits == d, self.set_add(move |f| f.digits = d, cx))).collect();
        let periods = [30u32, 60].into_iter().map(|s| (format!("{s} s"), period == s, self.set_add(move |f| f.period = s, cx))).collect();
        let algos = [OtpAlgorithm::Sha1, OtpAlgorithm::Sha256, OtpAlgorithm::Sha512]
            .into_iter()
            .map(|a| (a.as_str().to_string(), algorithm == a, self.set_add(move |f| f.algorithm = Some(a), cx)))
            .collect();
        // Wide: the form and the preview side by side. Narrow (the docked column): one column that
        // scrolls, with the error and Add right under the link, so a refused Enter is seen.
        let panel_width = f32::from(window.viewport_size().width);
        let wide = panel_width >= 900.0;
        let width = if wide { 520.0 } else { (panel_width - 40.0).clamp(200.0, 520.0) };
        let mut actions = Some(
            div()
                .flex()
                .flex_col()
                .when_some(error, |d, e| d.child(sans(12.0, W4, t.warnt).child(e)).child(div().h(px(8.0))))
                .child(
                    div()
                        .flex()
                        .items_center()
                        .gap(px(6.0))
                        .child(primary_btn("add-code", "Add", "↵", 28.0, None, cx.listener(|p, _: &ClickEvent, w, cx| p.add_code(w, cx)), cx))
                        .child(text_btn("add-cancel", "Cancel", "Esc", 28.0, Some(Box::new(cx.listener(|p, _: &ClickEvent, w, cx| p.close_codes_screen(w, cx)))), cx)),
                ),
        );
        let form = div()
            .w(px(width))
            .flex_none()
            .flex()
            .flex_col()
            .child(sans(14.0, W6, t.fg).child("Add a code"))
            .child(div().h(px(10.0)))
            .child(label("Paste an otpauth:// link"))
            .child(text_input(&link, if wide { 500.0 } else { width }, true, focused(&link, cx), None, &t))
            .when(!wide, |d| d.child(div().h(px(10.0))).children(actions.take()))
            .child(div().h(px(12.0)))
            .child(label("Or type it in"))
            .child(
                div()
                    .flex()
                    .flex_wrap()
                    .gap(px(8.0))
                    .child(text_input(&issuer, 160.0, false, focused(&issuer, cx), None, &t))
                    .child(text_input(&account, 160.0, false, focused(&account, cx), None, &t))
                    .child(text_input(&secret, 160.0, true, focused(&secret, cx), None, &t)),
            )
            .child(div().h(px(8.0)))
            .child(
                div()
                    .flex()
                    .flex_wrap()
                    .items_center()
                    .gap_x(px(18.0))
                    .gap_y(px(4.0))
                    .child(segmented("add-kind", kinds, true, &t))
                    .child(segmented("add-digits", digit_opts, kind != OtpKind::Steam, &t))
                    .child(segmented("add-period", periods, kind == OtpKind::Totp, &t))
                    .child(segmented("add-algorithm", algos, kind != OtpKind::Steam, &t)),
            );
        let preview_code = draft.as_ref().ok().and_then(|d| d.as_ref()).and_then(|(p, ..)| generate(p, now_ms()).ok());
        let preview = div()
            .w(px(if wide { 300.0 } else { width }))
            .flex_none()
            .flex()
            .flex_col()
            .child(label("Preview"))
            .child(div().h(px(4.0)))
            .child(match draft.as_ref().ok().and_then(|d| d.clone()) {
                Some((p, issuer, account)) => {
                    let facts: Vec<String> = [
                        Some(p.kind.label().to_string()),
                        (p.kind != OtpKind::Steam).then(|| format!("{} digits", p.digits)),
                        (p.kind != OtpKind::Hotp).then(|| format!("{} s", p.period)),
                        (p.kind != OtpKind::Steam).then(|| p.algorithm.as_str().to_string()),
                    ]
                    .into_iter()
                    .flatten()
                    .collect();
                    div()
                        .flex()
                        .flex_col()
                        .child(sans(15.0, W6, t.fg).truncate().child(if issuer.is_empty() { "Unnamed".to_string() } else { issuer }))
                        .when(!account.is_empty(), |d| d.child(sans(12.0, W4, t.ink(t.t3)).truncate().child(account)))
                        .child(div().h(px(10.0)))
                        .when_some(preview_code, |d, c| d.child(mono(30.0, W6, t.fg).child(group_code(&c))))
                        .child(div().h(px(6.0)))
                        .child(sans(12.0, W4, t.ink(t.t3)).child(facts.join(" · ")))
                        .into_any_element()
                }
                None => sans(13.0, W4, t.ink(t.t3)).child("The code shows here as you type.").into_any_element(),
            })
            .when_some(actions, |d, a| d.child(div().h(px(12.0))).child(a));
        let _ = MONO;
        if !wide {
            return div()
                .id("add-code-column")
                .size_full()
                .overflow_y_scroll()
                .child(div().pt(px(14.0)).px(px(20.0)).pb(px(12.0)).flex().flex_col().items_start().gap(px(16.0)).child(form).child(preview))
                .into_any_element();
        }
        div()
            .id("add-code-view")
            .size_full()
            .overflow_x_scroll()
            .flex()
            .items_start()
            // In the middle when there's room for it all.
            .child(div().flex_none().min_w_full().pt(px(14.0)).px(px(20.0)).pb(px(12.0)).flex().items_start().justify_center().gap(px(32.0)).child(form).child(preview))
            .into_any_element()
    }

    /// Keys on Add, Import and Manage: Esc goes back; the rest are the fields'.
    pub(super) fn codes_screen_key(&mut self, ev: &KeyDownEvent, window: &mut Window, cx: &mut Context<Self>) -> bool {
        if ev.keystroke.key == "escape" {
            self.close_codes_screen(window, cx);
            return true;
        }
        false
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rows_scroll_only_when_cut_off() {
        // A column 600 high: five rows of 116.
        assert_eq!(reveal_offset(0, ROW_H, 0.0, 600.0), 0.0);
        assert_eq!(reveal_offset(3, ROW_H, 0.0, 600.0), 0.0);
        assert_eq!(reveal_offset(7, ROW_H, 0.0, 600.0), 7.0 * 116.0 + 136.0 - 600.0);
        assert_eq!(reveal_offset(1, ROW_H, 400.0, 600.0), 116.0);
    }
}
