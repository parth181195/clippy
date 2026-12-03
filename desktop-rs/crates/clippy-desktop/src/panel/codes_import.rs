//! Import from Ente Auth: Choose export → Unlock → Review → Done. Port of 0.5's
//! `codes/import_view.dart`. Decrypted secrets live only in this flow, until Import, leaving, or
//! 10 minutes.

use std::collections::BTreeSet;
use std::path::{Path, PathBuf};

use clippy_core::codes::{self, EnteInput, EnteParse, detect_ente_input, parse_ente_plain};
use clippy_core::ente::{EnteError, decrypt_ente_export};
use clippy_core::otp::OtpKind;
use gpui_kit::ElementId;

use super::*;
use crate::controls::text_input;

#[derive(Clone, Copy, PartialEq, Eq, Default)]
enum Step {
    #[default]
    Choose,
    Unlock,
    Decrypting,
    Review,
    Done,
}

#[derive(Default)]
pub(super) struct ImportUi {
    step: Step,
    path_input: Option<Entity<InputState>>,
    password_input: Option<Entity<InputState>>,
    /// The file the export came from (Delete export file), when it came from one.
    path: Option<PathBuf>,
    content: Option<String>,
    error: Option<String>,
    parsed: Option<EnteParse>,
    dupes: Vec<bool>,
    chosen: BTreeSet<usize>,
    imported: usize,
    deleted: bool,
    /// A decrypt that's running, and when it started; a newer generation drops an older result.
    started: i64,
    generation: u64,
    running: bool,
    expires: i64,
    recent: Option<Vec<PathBuf>>,
}

fn export_name(p: &Path) -> bool {
    p.extension().and_then(|e| e.to_str()).is_some_and(|e| e.eq_ignore_ascii_case("json") || e.eq_ignore_ascii_case("txt"))
}

fn home() -> Option<PathBuf> {
    std::env::var_os(if cfg!(windows) { "USERPROFILE" } else { "HOME" }).map(PathBuf::from)
}

/// The five newest exports in Downloads: regular files only.
fn recent_downloads() -> Vec<PathBuf> {
    let Some(home) = home() else { return Vec::new() };
    let Ok(dir) = std::fs::read_dir(home.join("Downloads")) else { return Vec::new() };
    let mut files: Vec<(PathBuf, std::time::SystemTime)> = dir
        .flatten()
        .filter_map(|e| {
            let meta = e.metadata().ok()?;
            if !(meta.is_file() && export_name(&e.path())) {
                return None;
            }
            Some((e.path(), meta.modified().ok()?))
        })
        .collect();
    files.sort_by(|a, b| b.1.cmp(&a.1));
    files.into_iter().take(5).map(|(p, _)| p).collect()
}

impl Panel {
    fn imp(&mut self) -> &mut ImportUi {
        &mut self.codes_ui.import
    }

    fn import_fail(&mut self, message: &str, cx: &mut Context<Self>) {
        self.imp().error = Some(message.into());
        cx.notify();
    }

    /// A path the person typed or chose, or pasted text.
    fn import_load(&mut self, raw: &str, cx: &mut Context<Self>) {
        let raw = raw.trim();
        if raw.is_empty() {
            return;
        }
        // Pasted text (an export, a link) rather than a path.
        if raw.contains("://") || raw.starts_with('{') || raw.contains('\n') {
            return self.import_take(raw.to_string(), None, cx);
        }
        let path = match raw.strip_prefix("~\\").or_else(|| raw.strip_prefix("~/")) {
            Some(rest) => home().map(|h| h.join(rest)).unwrap_or_else(|| PathBuf::from(raw)),
            None => PathBuf::from(raw.trim_matches('"')),
        };
        if !export_name(&path) {
            return self.import_fail("Choose the .txt or .json file Ente Auth exported.", cx);
        }
        let Ok(meta) = std::fs::symlink_metadata(&path) else { return self.import_fail("There’s no file at that path.", cx) };
        if !meta.is_file() {
            return self.import_fail("There’s no file at that path.", cx);
        }
        if meta.len() > 4 * 1024 * 1024 {
            return self.import_fail("That file is over 4 MB, too big for an Ente Auth export.", cx);
        }
        match std::fs::read(&path) {
            Ok(bytes) => match String::from_utf8(bytes) {
                Ok(text) => self.import_take(text, Some(path), cx),
                Err(_) => self.import_fail("That file isn’t text, so it isn’t an Ente Auth export.", cx),
            },
            Err(_) => self.import_fail("That file can’t be read.", cx),
        }
    }

    fn import_take(&mut self, content: String, path: Option<PathBuf>, cx: &mut Context<Self>) {
        if !self.cipher.as_ref().is_some_and(|c| c.available()) {
            let problem = self.cipher.as_ref().map_or("Codes aren’t available on this computer.".into(), |c| c.problem());
            return self.import_fail(&problem, cx);
        }
        match detect_ente_input(&content) {
            EnteInput::ShareLink => self.import_fail(
                "Share links carry only temporary codes, not the secrets. Export your codes from Ente Auth instead: Settings → Data → Export codes.",
                cx,
            ),
            EnteInput::Unrecognised => self.import_fail("This doesn’t look like an Ente Auth export.", cx),
            EnteInput::Encrypted => {
                let u = self.imp();
                u.content = Some(content);
                u.path = path;
                u.error = None;
                u.step = Step::Unlock;
                u.password_input = None;
                cx.notify();
            }
            EnteInput::Plain => {
                self.imp().path = path;
                self.import_review(parse_ente_plain(&content), cx);
            }
        }
    }

    fn import_review(&mut self, r: EnteParse, cx: &mut Context<Self>) {
        if r.items.is_empty() {
            return self.import_fail("No codes found in this export.", cx);
        }
        let dupes: Vec<bool> = {
            let db = self.db.lock().unwrap();
            r.items.iter().map(|p| codes::is_duplicate(&db, &p.params.secret, &p.issuer, &p.account).unwrap_or(false)).collect()
        };
        let expires = now_ms() + 10 * 60_000;
        let u = self.imp();
        u.chosen = (0..r.items.len()).filter(|&i| !dupes[i]).collect();
        u.dupes = dupes;
        u.parsed = Some(r);
        u.content = None;
        u.error = None;
        u.step = Step::Review;
        u.expires = expires;
        // The secrets go after 10 minutes.
        cx.spawn(async move |this, cx| {
            cx.background_executor().timer(Duration::from_secs(600)).await;
            let _ = this.update(cx, |p, cx| {
                let u = &mut p.codes_ui.import;
                if u.step == Step::Review && u.expires == expires {
                    u.parsed = None;
                    u.step = Step::Choose;
                    u.error = Some("The import timed out. Choose the file again.".into());
                    cx.notify();
                }
            });
        })
        .detach();
        cx.notify();
    }

    fn import_unlock(&mut self, cx: &mut Context<Self>) {
        let password = self.imp().password_input.as_ref().map(|e| e.read(cx).value().to_string()).unwrap_or_default();
        let Some(content) = self.imp().content.clone() else { return };
        if password.is_empty() {
            return;
        }
        // Argon2 can't be stopped once it runs: one at a time, so retries can't pile up.
        if self.imp().running {
            return self.import_fail("The last attempt is still finishing. Try again in a moment.", cx);
        }
        let u = self.imp();
        u.generation += 1;
        let generation = u.generation;
        u.running = true;
        u.started = now_ms();
        u.step = Step::Decrypting;
        u.error = None;
        let task = cx.background_executor().spawn(async move { decrypt_ente_export(&content, &password) });
        // The seconds count up while it runs.
        cx.spawn(async move |this, cx| {
            loop {
                cx.background_executor().timer(Duration::from_secs(1)).await;
                let still = this.update(cx, |p, cx| {
                    cx.notify();
                    p.codes_ui.import.step == Step::Decrypting && p.codes_ui.import.generation == generation
                });
                if !matches!(still, Ok(true)) {
                    break;
                }
            }
        })
        .detach();
        cx.spawn(async move |this, cx| {
            let result = task.await;
            let _ = this.update(cx, |p, cx| {
                p.codes_ui.import.running = false;
                if p.codes_ui.import.generation != generation || p.codes_ui.import.step != Step::Decrypting {
                    return; // cancelled, or the screen moved on
                }
                match result {
                    Ok(text) => p.import_review(parse_ente_plain(&text), cx),
                    Err(e) => {
                        let u = &mut p.codes_ui.import;
                        u.step = Step::Unlock;
                        u.password_input = None; // the field comes back empty: so does the password
                        u.error = Some(match e {
                            EnteError::WrongPassword => "Wrong password: the export couldn’t be decrypted.".into(),
                            EnteError::Bad(m) => m,
                        });
                        cx.notify();
                    }
                }
            });
        })
        .detach();
        cx.notify();
    }

    fn import_commit(&mut self, cx: &mut Context<Self>) {
        let Some(cipher) = self.cipher() else { return };
        let Some(parsed) = self.imp().parsed.take() else { return };
        let items: Vec<_> = self.imp().chosen.iter().filter_map(|&i| parsed.items.get(i).cloned()).collect();
        drop(parsed);
        let n = codes::import_all(&self.db.lock().unwrap(), cipher.as_ref(), &items, now_ms());
        let u = self.imp();
        match n {
            Ok(n) => {
                u.imported = n;
                u.step = Step::Done;
            }
            Err(e) => u.error = Some(e.to_string()),
        }
        cx.notify();
    }

    /// Only the exact file chosen, only a regular .json or .txt.
    fn import_delete_export(&mut self, cx: &mut Context<Self>) {
        let Some(path) = self.imp().path.clone().filter(|p| export_name(p)) else { return };
        if !std::fs::symlink_metadata(&path).is_ok_and(|m| m.is_file()) {
            return;
        }
        match std::fs::remove_file(&path) {
            Ok(()) => self.imp().deleted = true,
            Err(_) => self.imp().error = Some("The export file couldn’t be deleted.".into()),
        }
        cx.notify();
    }

    fn import_open_codes(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        self.codes_ui.import = ImportUi::default();
        self.codes_ui.from_settings = false;
        self.tab = Tab::Codes;
        self.close_codes_screen(window, cx);
        self.refresh(cx);
        self.sync_placeholder(window, cx);
    }

    /// Keys on Import. Esc steps back; Ctrl V on Choose takes the clipboard as an export.
    pub(super) fn import_key(&mut self, ev: &KeyDownEvent, window: &mut Window, cx: &mut Context<Self>) -> bool {
        let ks = &ev.keystroke;
        let step = self.imp().step;
        if ks.key == "escape" {
            match step {
                Step::Decrypting => {
                    let u = self.imp();
                    u.generation += 1; // the running result is dropped
                    u.step = Step::Unlock;
                    u.password_input = None;
                    cx.notify();
                }
                Step::Unlock | Step::Review => {
                    let u = self.imp();
                    u.parsed = None;
                    u.content = None;
                    u.step = Step::Choose;
                    u.error = None;
                    u.recent = None;
                    cx.notify();
                }
                Step::Choose | Step::Done => {
                    self.codes_ui.import = ImportUi::default();
                    self.close_codes_screen(window, cx);
                }
            }
            return true;
        }
        if step == Step::Choose && ks.key == "v" && ks.modifiers.control && !ks.modifiers.alt {
            if let Some(text) = clippy_platform::read_text() {
                if text.contains('\n') || text.contains("://") || text.trim_start().starts_with('{') {
                    self.import_take(text, None, cx);
                } else {
                    self.import_load(&text, cx);
                }
            }
            return true;
        }
        if ks.key == "enter" && !ev.is_held {
            match step {
                Step::Review => {
                    self.import_commit(cx);
                    return true;
                }
                Step::Done => {
                    self.import_open_codes(window, cx);
                    return true;
                }
                _ => {}
            }
        }
        false
    }

    fn import_field(&mut self, password: bool, window: &mut Window, cx: &mut Context<Self>) -> Entity<InputState> {
        let slot = if password { &self.codes_ui.import.password_input } else { &self.codes_ui.import.path_input };
        if let Some(e) = slot {
            return e.clone();
        }
        let e = cx.new(|cx| {
            let mut s = InputState::new(window, cx).masked(password);
            s.set_placeholder(if password { "Export password" } else { if cfg!(windows) { "Downloads\\ente-codes.txt, or paste the export" } else { "~/Downloads/ente-codes.txt, or paste the export" } }, window, cx);
            s
        });
        cx.subscribe_in(&e, window, move |p: &mut Panel, state, ev: &InputEvent, _, cx| match ev {
            InputEvent::PressEnter { .. } => {
                if password {
                    p.import_unlock(cx)
                } else {
                    let v = state.read(cx).value().to_string();
                    p.import_load(&v, cx)
                }
            }
            _ => cx.notify(),
        })
        .detach();
        e.update(cx, |s, cx| s.focus(window, cx));
        if password {
            self.codes_ui.import.password_input = Some(e.clone());
        } else {
            self.codes_ui.import.path_input = Some(e.clone());
        }
        e
    }

    pub(super) fn render_import(&mut self, window: &mut Window, cx: &mut Context<Self>) -> AnyElement {
        let t = theme(cx).clone();
        let step = self.imp().step;
        let at = match step {
            Step::Choose => 0,
            Step::Unlock | Step::Decrypting => 1,
            Step::Review => 2,
            Step::Done => 3,
        };
        const STEPS: [&str; 4] = ["Choose export", "Unlock", "Review", "Done"];
        // The docked column has no room for the steps beside the step: they become one line above.
        let panel_width = f32::from(window.viewport_size().width);
        let narrow = panel_width < 600.0;
        let field_width = (if narrow { panel_width } else { panel_width - 200.0 } - 48.0 - 90.0).clamp(140.0, 420.0);
        let steps = div()
            .w(px(200.0))
            .flex_none()
            .pt(px(14.0))
            .pl(px(16.0))
            .pr(px(12.0))
            .pb(px(12.0))
            .border_r_1()
            .border_color(t.ink(t.hl))
            .flex()
            .flex_col()
            .child(sans(14.0, W6, t.fg).truncate().child("Import from Ente Auth"))
            .child(div().h(px(12.0)))
            .children(STEPS.into_iter().enumerate().map(|(i, s)| {
                let on = i == at;
                div()
                    .h(px(28.0))
                    .flex()
                    .items_center()
                    .gap(px(10.0))
                    .child(sans(12.0, W4, if on { t.fg } else { t.ink(t.t3) }).child((i + 1).to_string()))
                    .child(sans(13.0, if on { W5 } else { W4 }, if on { t.fg } else { t.ink(t.t3) }).child(s))
            }));
        let mut body: Vec<AnyElement> = Vec::new();
        match step {
            Step::Choose => {
                let field = self.import_field(false, window, cx);
                let focused = field.read(cx).focus_handle(cx).is_focused(window);
                let recent = self.imp().recent.get_or_insert_with(recent_downloads).clone();
                body.push(sans(13.0, W4, t.ink(t.t2)).child("In Ente Auth: Settings → Data → Export codes").into_any_element());
                body.push(div().h(px(10.0)).into_any_element());
                body.push(
                    div()
                        .flex()
                        .flex_wrap()
                        .items_center()
                        .gap(px(8.0))
                        .child(text_input(&field, field_width, true, focused, None, &t))
                        .child(primary_btn(
                            "import-open",
                            "Open",
                            "↵",
                            28.0,
                            None,
                            cx.listener(|p, _: &ClickEvent, _, cx| {
                                let v = p.codes_ui.import.path_input.as_ref().map(|e| e.read(cx).value().to_string()).unwrap_or_default();
                                p.import_load(&v, cx)
                            }),
                            cx,
                        ))
                        .into_any_element(),
                );
                if !recent.is_empty() {
                    body.push(div().h(px(10.0)).into_any_element());
                    body.push(sans(12.0, W4, t.ink(t.t3)).child("Recent downloads").into_any_element());
                    for (i, f) in recent.into_iter().enumerate() {
                        let name = f.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
                        let path = f.display().to_string();
                        body.push(
                            text_btn(
                                ElementId::Name(format!("recent-{i}").into()),
                                &name,
                                "",
                                26.0,
                                Some(Box::new(cx.listener(move |p, _: &ClickEvent, _, cx| p.import_load(&path, cx)))),
                                cx,
                            )
                            .into_any_element(),
                        );
                    }
                }
            }
            Step::Unlock => {
                let field = self.import_field(true, window, cx);
                let focused = field.read(cx).focus_handle(cx).is_focused(window);
                body.push(sans(13.0, W4, t.ink(t.t2)).child("This export is encrypted. Enter the password you set when exporting.").into_any_element());
                body.push(div().h(px(10.0)).into_any_element());
                body.push(
                    div()
                        .flex()
                        .flex_wrap()
                        .items_center()
                        .gap(px(8.0))
                        .child(text_input(&field, field_width.min(300.0), false, focused, None, &t))
                        .child(primary_btn("import-unlock", "Unlock", "↵", 28.0, None, cx.listener(|p, _: &ClickEvent, _, cx| p.import_unlock(cx)), cx))
                        .into_any_element(),
                );
            }
            Step::Decrypting => {
                let secs = (now_ms() - self.imp().started).max(0) / 1000;
                body.push(sans(13.0, W4, t.fg).child(format!("Decrypting… {secs}s")).into_any_element());
                body.push(div().h(px(10.0)).into_any_element());
                body.push(div().w(px(320.0)).h(px(2.0)).bg(t.ink(0.12)).child(div().h_full().w(relative(((secs % 10) as f32 + 1.0) / 10.0)).bg(t.ring)).into_any_element());
                body.push(div().h(px(10.0)).into_any_element());
                body.push(
                    text_btn(
                        "import-cancel",
                        "Cancel",
                        "Esc",
                        28.0,
                        Some(Box::new(cx.listener(|p, _: &ClickEvent, _, cx| {
                            let u = &mut p.codes_ui.import;
                            u.generation += 1;
                            u.step = Step::Unlock;
                            u.password_input = None;
                            cx.notify();
                        }))),
                        cx,
                    )
                    .into_any_element(),
                );
            }
            Step::Review => {
                let u = &self.codes_ui.import;
                let r = u.parsed.as_ref().unwrap();
                let dupes = u.dupes.iter().filter(|d| **d).count();
                let mut counts = vec![format!("{} {}", r.items.len(), if r.items.len() == 1 { "code" } else { "codes" })];
                if r.trashed > 0 {
                    counts.push(format!("{} in Ente’s trash skipped", r.trashed));
                }
                if dupes > 0 {
                    counts.push(format!("{dupes} already in Clippy"));
                }
                if r.invalid > 0 {
                    counts.push(format!("{} unreadable skipped", r.invalid));
                }
                let chosen = u.chosen.len();
                let rows: Vec<(usize, String, &'static str, bool, bool)> = r
                    .items
                    .iter()
                    .enumerate()
                    .map(|(i, item)| {
                        let mut name = if item.issuer.is_empty() { "Unnamed".to_string() } else { item.issuer.clone() };
                        if !item.account.is_empty() {
                            name.push_str(&format!(" · {}", item.account));
                        }
                        let kind = match item.params.kind {
                            OtpKind::Totp => "",
                            OtpKind::Hotp => "HOTP",
                            OtpKind::Steam => "Steam",
                        };
                        (i, name, kind, u.dupes[i], u.chosen.contains(&i))
                    })
                    .collect();
                body.push(sans(13.0, W4, t.ink(t.t2)).child(counts.join(" · ")).into_any_element());
                body.push(div().h(px(8.0)).into_any_element());
                body.push(
                    div()
                        .flex()
                        .flex_wrap()
                        .gap_y(px(4.0))
                        .items_center()
                        .child(text_btn(
                            "import-all",
                            "Select all",
                            "",
                            28.0,
                            Some(Box::new(cx.listener(|p, _: &ClickEvent, _, cx| {
                                let u = &mut p.codes_ui.import;
                                u.chosen = (0..u.dupes.len()).filter(|&i| !u.dupes[i]).collect();
                                cx.notify();
                            }))),
                            cx,
                        ))
                        .child(text_btn(
                            "import-none",
                            "None",
                            "",
                            28.0,
                            Some(Box::new(cx.listener(|p, _: &ClickEvent, _, cx| {
                                p.codes_ui.import.chosen.clear();
                                cx.notify();
                            }))),
                            cx,
                        ))
                        .child(div().w(px(12.0)))
                        .child(
                            primary_btn(
                                "import-commit",
                                &format!("Import {chosen} {}", if chosen == 1 { "code" } else { "codes" }),
                                "↵",
                                28.0,
                                None,
                                cx.listener(|p, _: &ClickEvent, _, cx| p.import_commit(cx)),
                                cx,
                            )
                            .when(chosen == 0, |d| d.opacity(0.5)),
                        )
                        .into_any_element(),
                );
                body.push(div().h(px(6.0)).into_any_element());
                body.push(
                    div()
                        .flex()
                        .flex_wrap()
                        .gap_x(px(16.0))
                        .gap_y(px(2.0))
                        .children(rows.into_iter().map(|(i, name, kind, dupe, on)| {
                            div()
                                .id(("import-row", i))
                                .w(px(300.0))
                                .h(px(28.0))
                                .flex()
                                .items_center()
                                .when(dupe, |d| d.opacity(0.45))
                                .when(!dupe, |d| {
                                    d.cursor_pointer().on_click(cx.listener(move |p, _: &ClickEvent, _, cx| {
                                        let c = &mut p.codes_ui.import.chosen;
                                        if !c.remove(&i) {
                                            c.insert(i);
                                        }
                                        cx.notify();
                                    }))
                                })
                                .child(
                                    div()
                                        .size(px(14.0))
                                        .rounded(px(3.0))
                                        .border_1()
                                        .border_color(if on { t.pri } else { t.ink(t.t3) })
                                        .when(on, |d| d.bg(t.pri)),
                                )
                                .child(div().w(px(10.0)))
                                .child(sans(13.0, W4, t.fg).flex_1().min_w_0().truncate().child(name))
                                .child(sans(11.0, W4, t.ink(t.t3)).child(if dupe { "in Clippy" } else { kind }))
                        }))
                        .into_any_element(),
                );
            }
            Step::Done => {
                let (n, has_path, deleted) = (self.imp().imported, self.imp().path.is_some(), self.imp().deleted);
                body.push(sans(18.0, W6, t.fg).child(format!("{n} {} imported", if n == 1 { "code" } else { "codes" })).into_any_element());
                body.push(div().h(px(6.0)).into_any_element());
                body.push(sans(13.0, W4, t.ink(t.t2)).child("They’re generated on this computer, never saved to history or sent to your phone.").into_any_element());
                body.push(div().h(px(12.0)).into_any_element());
                body.push(
                    div()
                        .flex()
                        .flex_wrap()
                        .items_center()
                        .gap(px(6.0))
                        .child(primary_btn("import-open-codes", "Open codes", "↵", 28.0, None, cx.listener(|p, _: &ClickEvent, w, cx| p.import_open_codes(w, cx)), cx))
                        .when(has_path, |d| {
                            if deleted {
                                d.child(sans(12.0, W4, t.ink(t.t3)).child("Export file deleted"))
                            } else {
                                d.child(text_btn(
                                    "import-delete-file",
                                    "Delete export file",
                                    "",
                                    28.0,
                                    Some(Box::new(cx.listener(|p, _: &ClickEvent, _, cx| p.import_delete_export(cx)))),
                                    cx,
                                ))
                            }
                        })
                        .into_any_element(),
                );
            }
        }
        if let Some(e) = self.imp().error.clone() {
            body.push(div().h(px(10.0)).into_any_element());
            body.push(sans(12.0, W4, t.warnt).max_w(px(640.0)).child(e).into_any_element());
        }
        let body = div().id("import-body").flex_1().min_w_0().min_h_0().overflow_y_scroll().pt(px(14.0)).px(px(if narrow { 16.0 } else { 24.0 })).pb(px(12.0)).flex().flex_col().children(body);
        if narrow {
            let line = sans(13.0, W6, t.fg).truncate().child(format!("Import from Ente Auth · {} of 4 · {}", at + 1, STEPS[at]));
            return div().size_full().flex().flex_col().child(div().pt(px(12.0)).px(px(16.0)).flex_none().child(line)).child(body).into_any_element();
        }
        div().size_full().flex().child(steps).child(body).into_any_element()
    }
}
