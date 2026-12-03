//! The panel's overlays: Ctrl+P's type menu, the right-click menu and Ctrl+K's palette. Port of
//! 0.5's `type_menu.dart`, `context_menu.dart`, `palette.dart` and their parts of `keymap.dart`
//! and `panel_view.dart`.

use gpui_kit::{MouseButton, MouseDownEvent, rgba};

use super::*;
use crate::menu::{
    Act, MenuItem, POP_PAD, ROW_H, SEP_H, anchored, dash_question, group_head, menu_row, run_command, separator,
};
use crate::meta::split_url;
use crate::ui::popover;

/// Two 184 columns, a hairline between, 4 of padding each side.
const TYPE_MENU_WIDTH: f32 = 4.0 + 184.0 + 9.0 + 184.0 + 4.0;
const CONTEXT_WIDTH: f32 = 240.0;
const TYPE_ROWS: usize = ContentType::CHIP_ORDER.len() + DateToken::ALL.len();

pub(super) enum Overlay {
    TypeMenu { index: usize, dates: [i64; 4] },
    Context { clip: i64, at: (f32, f32), index: usize },
    Palette { clip: Option<i64>, index: usize, input: Entity<InputState>, scroll: ScrollHandle },
    /// `?`: every key, in six groups.
    Sheet,
    /// A first-run tip, 0–2. It never takes focus: typing still searches.
    Tip(u8),
}

/// The three first-run tips.
const TIPS: [(&str, &str); 3] = [
    ("Just start typing", "The search box already has focus. Use the arrow keys to move, Enter to paste and Esc to close."),
    ("Keep what matters", "Ctrl S keeps a clip in Favourites. Ctrl Shift P pins it to the front."),
    ("Everything else is in Ctrl K", "Every action for the selected clip, and Clippy's own, is one search away."),
];

/// A chord as the sheet shows it: `Ctrl+Shift+V` is `Ctrl Shift V`.
fn chord_text(chord: &str) -> String {
    chord.replace('+', " ")
}

impl Panel {
    // ── Opening and closing ──

    pub(super) fn open_type_menu(&mut self, cx: &mut Context<Self>) {
        let now = now_ms();
        let mut dates = [0; 4];
        {
            let db = self.db.lock().unwrap();
            for (i, d) in DateToken::ALL.into_iter().enumerate() {
                let args = ListClipsArgs { date: Some(d), now: Some(now), ..Default::default() };
                dates[i] = db.count_clips(&args).unwrap_or(0);
            }
        }
        self.overlay = Some(Overlay::TypeMenu { index: 0, dates });
        cx.notify();
    }

    /// Right-click: selects the clip (unless several are chosen) and opens its menu there.
    pub(super) fn open_context(&mut self, id: i64, at: (f32, f32), cx: &mut Context<Self>) {
        if !self.multi() {
            self.select(id, cx);
        }
        self.overlay = Some(Overlay::Context { clip: id, at, index: 0 });
        cx.notify();
    }

    pub(super) fn open_palette(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let input = cx.new(|cx| {
            let mut s = InputState::new(window, cx);
            s.set_placeholder("Search actions…", window, cx);
            s
        });
        cx.subscribe_in(&input, window, |p: &mut Panel, _, ev: &InputEvent, _, cx| {
            if let InputEvent::Change = ev
                && let Some(Overlay::Palette { index, .. }) = p.overlay.as_mut()
            {
                *index = 0;
                cx.notify();
            }
        })
        .detach();
        input.update(cx, |s, cx| s.focus(window, cx));
        self.overlay = Some(Overlay::Palette { clip: self.selected, index: 0, input, scroll: ScrollHandle::new() });
        cx.notify();
    }

    pub(super) fn open_sheet(&mut self, cx: &mut Context<Self>) {
        self.overlay = Some(Overlay::Sheet);
        cx.notify();
    }

    /// Shows the next tip once there's history to try it on.
    pub(super) fn show_tip_if_due(&mut self, cx: &mut Context<Self>) {
        let step = self.settings.ui_tip_step.clamp(0, 3);
        if step < 3 && self.overlay.is_none() && self.view == View::List && self.counts.all > 0 {
            self.overlay = Some(Overlay::Tip(step as u8));
            cx.notify();
        }
    }

    fn set_tip_step(&mut self, step: i64, cx: &mut Context<Self>) {
        let previous = self.settings.clone();
        self.settings.ui_tip_step = step;
        let _ = self.settings.save_changed(&previous, self.db.lock().unwrap().conn_mut());
        self.overlay = (step < 3).then_some(Overlay::Tip(step as u8));
        cx.notify();
    }

    /// Closes whatever overlay is open; the search field takes focus back from the palette.
    pub(super) fn close_overlay(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        if matches!(self.overlay.take(), Some(Overlay::Palette { .. })) {
            self.search.update(cx, |s, cx| s.focus(window, cx));
        }
        cx.notify();
    }

    // ── Items ──

    /// The type's custom actions: the default one shows Ctrl O on a link. Emoji has none.
    fn type_action_items(&self, c: &ClipDto) -> Vec<MenuItem> {
        if c.content_type == ContentType::Emoji {
            return Vec::new();
        }
        let actions = self.db.lock().unwrap().actions_for(c.content_type.as_str()).unwrap_or_default();
        actions
            .into_iter()
            .map(|a| {
                let keys = if a.is_default && c.content_type == ContentType::Link { "Ctrl O" } else { "" };
                MenuItem::new(a.label.clone(), Act::Run(c.id, a)).keys(keys)
            })
            .collect()
    }

    /// Favourite, pin and edit, as the menu and the palette list them.
    fn clip_state_items(c: &ClipDto, edit: &str) -> Vec<MenuItem> {
        vec![
            MenuItem::new(if c.is_favorite { "Remove from favourites" } else { "Favourite" }, Act::Favourite(c.id)).keys("Ctrl S"),
            MenuItem::new(if c.is_pinned { "Unpin" } else { "Pin to front" }, Act::Pin(c.id)).keys("Ctrl Shift P"),
            MenuItem::new(edit, Act::Edit(c.id)).keys("Ctrl E"),
        ]
    }

    /// With several phones, one item for each, with what happens.
    fn send_items(&mut self, c: &ClipDto) -> Vec<MenuItem> {
        if self.is_secret(c) {
            return Vec::new();
        }
        let phones = self.sync.as_ref().map(|s| s.phones()).unwrap_or_default();
        if phones.len() < 2 {
            return vec![MenuItem::new(self.send_label(c), Act::Send(c.id)).keys("Ctrl Shift S")];
        }
        phones
            .into_iter()
            .map(|p| {
                let note = if p.connected { "connected" } else { "offline · queue" };
                MenuItem::new(format!("Send to {}", p.device.label()), Act::SendTo(c.id, p.device.device_id.clone())).note(Some(note.into()))
            })
            .collect()
    }

    fn context_groups(&mut self, id: i64) -> Vec<Vec<MenuItem>> {
        let Some(c) = self.clips.iter().find(|c| c.id == id).cloned() else { return Vec::new() };
        let mut mid = self.send_items(&c);
        mid.extend(Self::clip_state_items(&c, "Edit"));
        [self.type_action_items(&c), mid, vec![MenuItem::new("Delete", Act::Delete(c.id)).keys("Del")]]
            .into_iter()
            .filter(|g| !g.is_empty())
            .collect()
    }

    fn palette_groups(&mut self, clip: Option<i64>, query: &str) -> Vec<(String, Vec<MenuItem>)> {
        let mut groups: Vec<(String, Vec<MenuItem>)> = Vec::new();
        if let Some(c) = clip.and_then(|id| self.clips.iter().find(|c| c.id == id).cloned()) {
            let shaped = c.is_text_shaped();
            let mut items = vec![
                MenuItem::new("Paste", Act::Paste(c.id)).keys("↵"),
                MenuItem::new("Paste as plain text", Act::PastePlain(c.id))
                    .keys("Shift ↵")
                    .enabled(shaped)
                    .note((!shaped).then(|| format!("{}s have no plain text", type_name(c.content_type)))),
                MenuItem::new("Copy only", Act::CopyOnly(c.id)).keys("Ctrl ↵"),
                MenuItem::new("Paste with Ctrl+Shift+V", Act::PasteShifted(c.id)),
            ];
            items.extend(self.send_items(&c));
            items.extend(Self::clip_state_items(&c, "Edit before pasting"));
            items.push(MenuItem::new("Delete", Act::Delete(c.id)).keys("Del"));
            groups.push(("Clip".into(), items));
            let typed = self.type_action_items(&c);
            if !typed.is_empty() {
                groups.push((format!("This {}", type_name(c.content_type).to_lowercase()), typed));
            }
        }
        // Clippy's own: each outbound transfer can be retried or cancelled from here.
        let mut own = Vec::new();
        for r in self.sync.as_ref().map(|s| s.transfer_rows()).unwrap_or_default().into_iter().filter(|r| r.outbound) {
            match r.status {
                clippy_sync::transfers::Status::Failed => own.push(MenuItem::new(format!("Retry sending {}", r.name), Act::RetryTransfer(r.id))),
                clippy_sync::transfers::Status::Running | clippy_sync::transfers::Status::Waiting => {
                    own.push(MenuItem::new(format!("Cancel sending {}", r.name), Act::CancelTransfer(r.id)))
                }
                clippy_sync::transfers::Status::Done => {}
            }
        }
        // Take screenshot first in Clippy's own, with its chord when one is set.
        own.insert(0, MenuItem::new("Take screenshot", Act::Screenshot).keys(&self.settings.hotkey_screenshot.replace('+', " ")));
        own.insert(1, MenuItem::new("Pick colour from screen", Act::PickColour));
        own.push(MenuItem::new("Pair a phone…", Act::Pair));
        own.push(MenuItem::new("Keyboard shortcuts", Act::Sheet).keys("?"));
        groups.push(("Clippy".into(), own));
        let q = query.trim().to_lowercase();
        groups
            .into_iter()
            .filter_map(|(head, items)| {
                let kept: Vec<MenuItem> = items.into_iter().filter(|i| q.is_empty() || i.label.to_lowercase().contains(&q)).collect();
                (!kept.is_empty()).then_some((head, kept))
            })
            .collect()
    }

    fn palette_items(&mut self, cx: &App) -> Vec<MenuItem> {
        let Some(Overlay::Palette { clip, input, .. }) = &self.overlay else { return Vec::new() };
        let (clip, q) = (*clip, input.read(cx).value().to_string());
        self.palette_groups(clip, &q).into_iter().flat_map(|(_, i)| i).collect()
    }

    // ── Running ──

    pub(super) fn run_act(&mut self, act: Act, window: &mut Window, cx: &mut Context<Self>) {
        match act {
            Act::Paste(id) | Act::PastePlain(id) => self.paste(id, cx),
            Act::PasteShifted(id) => self.paste_with(id, true, cx),
            Act::CopyOnly(id) => self.copy_only(id, cx),
            Act::Send(id) => self.send_to_phone(id, None, cx),
            Act::SendTo(id, device) => self.send_to_phone(id, Some(&device), cx),
            Act::Favourite(id) => self.toggle_favourite(id, cx),
            Act::Pin(id) => self.toggle_pin(id, cx),
            Act::Edit(id) => self.start_edit(id, cx),
            Act::Delete(id) => self.delete(id, false, cx),
            Act::Run(id, a) => self.run_action(id, a, cx),
            Act::SetType(t) => self.set_type(Some(t), window, cx),
            Act::SetDate(d) => self.set_date(Some(d), window, cx),
            Act::Pair => self.open_pair(window, cx),
            Act::Screenshot => self.take_screenshot(true, window, cx),
            Act::PickColour => self.pick_from_panel(window, cx),
            Act::RetryTransfer(id) => {
                if let Some(s) = self.sync.as_mut() {
                    s.retry_transfer(&id, now_ms());
                }
                cx.notify();
            }
            Act::CancelTransfer(id) => {
                if let Some(s) = self.sync.as_mut() {
                    s.cancel_transfer(&id);
                }
                cx.notify();
            }
            Act::Sheet => self.open_sheet(cx),
        }
    }

    /// A custom action: success hides the panel, failure says why, and a clip starting with "-"
    /// asks first. `open_url` hands the content to the shell; `run_command` runs the command with
    /// the content as its last argument, no shell, 5 s at most.
    fn run_action(&mut self, id: i64, a: ClipActionDto, cx: &mut Context<Self>) {
        let payload = self.db.lock().unwrap().clip_payload(id).ok().flatten();
        let Some((bytes, _)) = payload else { return self.show_toast("Action failed: clip not found", true, cx) };
        let content = String::from_utf8_lossy(&bytes).into_owned();
        if !self.dash.allows(id, a.id, &content) {
            return self.show_toast(&dash_question(&a.label), true, cx);
        }
        match a.kind {
            ActionKind::OpenUrl => {
                cx.open_url(content.trim());
                self.hide(false, cx);
            }
            ActionKind::RunCommand => {
                let Some(command) = a.command.clone() else { return self.show_toast("Action failed: unsupported action", true, cx) };
                let mut args = a.args.clone();
                args.push(content);
                cx.spawn(async move |this, cx| {
                    let result = cx
                        .background_executor()
                        .spawn(async move { run_command(&command, &args, Duration::from_secs(5)) })
                        .await;
                    let _ = this.update(cx, |p, cx| match result {
                        Ok(()) => p.hide(false, cx),
                        Err(e) => p.show_toast(&format!("Action failed: {e}"), true, cx),
                    });
                })
                .detach();
            }
        }
    }

    fn choose_menu(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let act = match self.overlay {
            Some(Overlay::TypeMenu { index, .. }) => Some(type_menu_act(index)),
            Some(Overlay::Context { clip, index, .. }) => {
                let items: Vec<MenuItem> = self.context_groups(clip).into_iter().flatten().collect();
                items.get(index.min(items.len().saturating_sub(1))).filter(|i| i.enabled).map(|i| i.act.clone())
            }
            Some(Overlay::Palette { index, .. }) => {
                let items = self.palette_items(cx);
                match items.get(index.min(items.len().saturating_sub(1))) {
                    Some(i) if i.enabled => Some(i.act.clone()),
                    // A disabled row, or nothing matched: the palette stays.
                    _ => return,
                }
            }
            _ => None,
        };
        self.close_overlay(window, cx);
        if let Some(act) = act {
            self.run_act(act, window, cx);
        }
    }

    fn move_menu(&mut self, delta: isize, cx: &mut Context<Self>) {
        let n = match self.overlay {
            Some(Overlay::TypeMenu { .. }) => TYPE_ROWS,
            Some(Overlay::Context { clip, .. }) => self.context_groups(clip).iter().map(Vec::len).sum(),
            Some(Overlay::Palette { .. }) => self.palette_items(cx).len(),
            _ => 0,
        };
        if n == 0 {
            return;
        }
        let step = |i: &mut usize| *i = (*i as isize + delta).rem_euclid(n as isize) as usize;
        match self.overlay.as_mut() {
            Some(Overlay::TypeMenu { index, .. }) | Some(Overlay::Context { index, .. }) => step(index),
            Some(Overlay::Palette { index, scroll, .. }) => {
                step(index);
                scroll.scroll_to_item(*index);
            }
            _ => {}
        }
        cx.notify();
    }

    /// Keys while an overlay is open. `Some(handled)` when the overlay took the key; `None` lets
    /// the panel's keymap have it (the right-click menu then closes, and the key acts on its clip).
    pub(super) fn overlay_key(&mut self, ev: &KeyDownEvent, window: &mut Window, cx: &mut Context<Self>) -> Option<bool> {
        let overlay = self.overlay.as_ref()?;
        let ks = &ev.keystroke;
        let (ctrl, alt) = (ks.modifiers.control, ks.modifiers.alt);
        let key = ks.key.as_str();
        match overlay {
            // The sheet holds the keys while it's up: only Esc and ? act, and they close it.
            Overlay::Sheet => {
                if key == "escape" || ks.key_char.as_deref() == Some("?") {
                    self.close_overlay(window, cx);
                }
                return Some(true);
            }
            Overlay::Tip(_) if key == "escape" => {
                self.close_overlay(window, cx);
                return Some(true);
            }
            Overlay::Tip(_) => return None,
            _ => {}
        }
        match key {
            "escape" => {
                self.close_overlay(window, cx);
                return Some(true);
            }
            "up" | "down" | "left" | "right" if !alt => {
                // The palette's field keeps left and right for its caret.
                if matches!(overlay, Overlay::Palette { .. }) && matches!(key, "left" | "right") {
                    return Some(false);
                }
                self.move_menu(if matches!(key, "up" | "left") { -1 } else { 1 }, cx);
                return Some(true);
            }
            "enter" => {
                if !ev.is_held {
                    self.choose_menu(window, cx);
                }
                return Some(true);
            }
            _ => {}
        }
        match overlay {
            // Ctrl+P again starts the menu over; other keys type into the search field.
            Overlay::TypeMenu { .. } if key == "p" && ctrl && !ks.modifiers.shift => {
                self.open_type_menu(cx);
                Some(true)
            }
            Overlay::TypeMenu { .. } | Overlay::Palette { .. } => Some(false),
            Overlay::Context { .. } | Overlay::Sheet | Overlay::Tip(_) => None,
        }
    }

    /// What a clip key acts on: the right-clicked clip while its menu is open (the menu then
    /// closes), else the selection.
    pub(super) fn key_target(&mut self, cx: &mut Context<Self>) -> Option<ClipDto> {
        if let Some(Overlay::Context { clip, .. }) = self.overlay {
            self.overlay = None;
            cx.notify();
            return self.clips.iter().find(|c| c.id == clip).cloned();
        }
        self.selected_clip().cloned()
    }

    // ── Rendering ──

    fn backdrop(&self, id: &'static str, dim: bool, cx: &mut Context<Self>) -> Stateful<Div> {
        let close = |p: &mut Panel, _: &MouseDownEvent, w: &mut Window, cx: &mut Context<Panel>| {
            cx.stop_propagation();
            p.close_overlay(w, cx);
        };
        div()
            .id(id)
            .absolute()
            .inset_0()
            .occlude()
            .when(dim, |d| d.bg(rgba(0x0000008C)))
            .on_mouse_down(MouseButton::Left, cx.listener(close))
            .on_mouse_down(MouseButton::Right, cx.listener(close))
    }

    pub(super) fn render_overlay(&mut self, window: &mut Window, cx: &mut Context<Self>) -> Option<AnyElement> {
        let t = theme(cx).clone();
        let viewport = window.viewport_size();
        let (w, h) = (f32::from(viewport.width), f32::from(viewport.height));
        match self.overlay.as_ref()? {
            Overlay::TypeMenu { index, dates } => {
                let (index, dates) = (*index, *dates);
                let left = 8f32.max(44f32.min(w - TYPE_MENU_WIDTH - 8.0));
                let row = |i: usize, label: &str, count: i64, cx: &mut Context<Self>| {
                    let sel = i == index;
                    menu_row(("type-menu", i), label, None, "", true, sel, true, &t)
                        .child(sans(12.0, W4, t.ink(t.t3)).flex_none().child(count.to_string()))
                        .on_click(cx.listener(move |p, _: &ClickEvent, w, cx| {
                            p.close_overlay(w, cx);
                            p.run_act(type_menu_act(i), w, cx);
                        }))
                };
                let by_type = |ty: ContentType| self.counts.by_type.iter().find(|(x, _)| *x == ty).map_or(0, |(_, n)| *n);
                let types = div().w(px(184.0)).flex().flex_col().child(group_head("Type", &t)).children(
                    ContentType::CHIP_ORDER.into_iter().enumerate().map(|(i, ty)| row(i, type_name(ty), by_type(ty), cx)).collect::<Vec<_>>(),
                );
                let when = div().w(px(184.0)).flex().flex_col().child(group_head("When", &t)).children(
                    DateToken::ALL
                        .into_iter()
                        .enumerate()
                        .map(|(i, d)| row(ContentType::CHIP_ORDER.len() + i, d.label(), dates[i], cx))
                        .collect::<Vec<_>>(),
                );
                let menu = popover(cx)
                    .w(px(TYPE_MENU_WIDTH))
                    .flex()
                    .items_start()
                    .child(types)
                    .child(div().w(px(1.0)).mx(px(4.0)).my(px(6.0)).self_stretch().bg(t.ink(t.hl)))
                    .child(when);
                Some(
                    div()
                        .absolute()
                        .inset_0()
                        .child(self.backdrop("type-menu-backdrop", false, cx))
                        .child(div().absolute().left(px(left)).top(px(52.0)).child(menu))
                        .into_any_element(),
                )
            }
            Overlay::Context { clip, at, index } => {
                let (clip, at, index) = (*clip, *at, *index);
                let groups = self.context_groups(clip);
                let rows: usize = groups.iter().map(Vec::len).sum();
                let height = POP_PAD * 2.0 + rows as f32 * ROW_H + groups.len().saturating_sub(1) as f32 * SEP_H;
                let (x, y) = anchored(at, (CONTEXT_WIDTH, height), (w, h));
                let mut children: Vec<AnyElement> = Vec::new();
                let mut i = 0;
                for (g, items) in groups.into_iter().enumerate() {
                    if g > 0 {
                        children.push(separator(&t).into_any_element());
                    }
                    for item in items {
                        let act = item.act.clone();
                        children.push(
                            menu_row(("context", i), &item.label, item.note.as_deref(), &item.keys, item.enabled, i == index, false, &t)
                                .on_click(cx.listener(move |p, _: &ClickEvent, w, cx| {
                                    p.close_overlay(w, cx);
                                    p.run_act(act.clone(), w, cx);
                                }))
                                .into_any_element(),
                        );
                        i += 1;
                    }
                }
                Some(
                    div()
                        .absolute()
                        .inset_0()
                        .child(self.backdrop("context-backdrop", false, cx))
                        .child(popover(cx).absolute().left(px(x)).top(px(y)).w(px(CONTEXT_WIDTH)).flex().flex_col().children(children))
                        .into_any_element(),
                )
            }
            Overlay::Sheet => Some(self.render_sheet(cx)),
            Overlay::Tip(step) => {
                let step = *step as i64;
                let (title, body) = TIPS[step.clamp(0, 2) as usize];
                // Docked, under the two 44 h header rows and across the column.
                let vertical = self.layout() == super::layouts::Layout::Vertical;
                let card = popover(cx)
                    .when(!vertical, |d| d.w(px(380.0)))
                    .pt(px(14.0))
                    .px(px(16.0))
                    .pb(px(12.0))
                    .flex()
                    .flex_col()
                    .child(sans(14.0, W6, t.fg).child(title))
                    .child(div().h(px(6.0)))
                    .child(sans(13.0, W4, t.ink(t.t2)).line_height(px(20.0)).child(body))
                    .child(div().h(px(6.0)))
                    .child(
                        div()
                            .flex()
                            .items_center()
                            .child(sans(12.0, W4, t.ink(t.t3)).flex_1().child(format!("Tip {} of 3", step + 1)))
                            .child(text_btn(
                                "tip-skip",
                                "Skip tips",
                                "",
                                26.0,
                                Some(Box::new(cx.listener(|p, _: &ClickEvent, _, cx| p.set_tip_step(3, cx)))),
                                cx,
                            ))
                            .child(div().w(px(4.0)))
                            .child(primary_btn(
                                "tip-next",
                                if step < 2 { "Next" } else { "Done" },
                                "",
                                26.0,
                                None,
                                cx.listener(move |p, _: &ClickEvent, _, cx| p.set_tip_step(step + 1, cx)),
                                cx,
                            )),
                    );
                Some(if vertical {
                    div().absolute().left(px(16.0)).right(px(16.0)).top(px(106.0)).child(card).into_any_element()
                } else {
                    div().absolute().left(px(12.0)).top(px(58.0)).child(card).into_any_element()
                })
            }
            Overlay::Palette { clip, index, input, scroll } => {
                let (clip, index, input, scroll) = (*clip, *index, input.clone(), scroll.clone());
                let q = input.read(cx).value().to_string();
                let groups = self.palette_groups(clip, &q);
                let n: usize = groups.iter().map(|(_, i)| i.len()).sum();
                let index = index.min(n.saturating_sub(1));
                let context = clip.and_then(|id| self.clips.iter().find(|c| c.id == id).cloned()).map(|c| {
                    if self.is_masked(&c) {
                        "a hidden clip".to_string()
                    } else if let Some((domain, path)) = (c.content_type == ContentType::Link).then(|| split_url(&c.preview)).flatten() {
                        format!("{domain}{path}")
                    } else {
                        c.preview.replace('\n', " ")
                    }
                });
                let mut rows: Vec<AnyElement> = Vec::new();
                let mut i = 0;
                for (head, items) in groups {
                    rows.push(group_head(&head, &t).into_any_element());
                    for item in items {
                        let act = item.act.clone();
                        let enabled = item.enabled;
                        rows.push(
                            menu_row(("palette", i), &item.label, item.note.as_deref(), &item.keys, enabled, i == index, true, &t)
                                .on_click(cx.listener(move |p, _: &ClickEvent, w, cx| {
                                    if enabled {
                                        p.close_overlay(w, cx);
                                        p.run_act(act.clone(), w, cx);
                                    }
                                }))
                                .into_any_element(),
                        );
                        i += 1;
                    }
                }
                let field = div()
                    .h(px(44.0))
                    .flex_none()
                    .px(px(14.0))
                    .flex()
                    .items_center()
                    .gap(px(10.0))
                    .border_b_1()
                    .border_color(t.ink(t.hl))
                    .child(div().flex_1().min_w_0().text_size(px(14.0)).text_color(t.fg).child(crate::ui::field(&input, 14.0)))
                    .when_some(context, |d, ctx| {
                        d.child(sans(12.0, W4, t.ink(t.t3)).max_w(px(260.0)).flex_none().truncate().child(format!("for “{ctx}”")))
                    });
                let list = div()
                    .id("palette-list")
                    .flex_1()
                    .min_h_0()
                    .overflow_y_scroll()
                    .track_scroll(&scroll)
                    .px(px(6.0))
                    .py(px(4.0))
                    .flex()
                    .flex_col()
                    .children(rows);
                let bar = crate::ui::scroll_thumb(&scroll, 8.0, t.ink(0.28));
                let list = div().relative().flex_1().min_h_0().flex().flex_col().child(list).child(bar);
                let height = (h - 28.0).max(120.0);
                Some(
                    div()
                        .absolute()
                        .inset_0()
                        .child(self.backdrop("palette-backdrop", true, cx))
                        .child(
                            div()
                                .absolute()
                                .top(px(14.0))
                                .left(px(((w - 600.0) / 2.0).max(0.0)))
                                .w(px(600f32.min(w)))
                                .h(px(height))
                                .child(popover(cx).p(px(0.0)).size_full().overflow_hidden().flex().flex_col().child(field).child(list)),
                        )
                        .into_any_element(),
                )
            }
        }
    }
}

impl Panel {
    /// The shortcuts sheet, `?`: Panel v2's six groups, and the global chords from settings.
    fn render_sheet(&mut self, cx: &mut Context<Self>) -> AnyElement {
        let t = theme(cx).clone();
        let s = &self.settings;
        let mut rest: Vec<(String, String)> = vec![("All actions".into(), "Ctrl K".into()), ("This sheet".into(), "?".into())];
        for (label, chord) in [("Open Clippy", &s.hotkey_panel), ("Paste last", &s.hotkey_paste_last), ("Take screenshot", &s.hotkey_screenshot)] {
            if !chord.is_empty() {
                rest.push((label.into(), chord_text(chord)));
            }
        }
        let fixed = |rows: &[(&str, &str)]| rows.iter().map(|(a, b)| (a.to_string(), b.to_string())).collect::<Vec<_>>();
        let groups: Vec<(&str, Vec<(String, String)>)> = vec![
            (
                "Find",
                fixed(&[
                    ("Search", "Just type"),
                    ("Filter by type", "Ctrl P"),
                    ("Remove last filter", "Backspace"),
                    ("All / Favourites", "Alt"),
                    ("Clear, then close", "Esc"),
                ]),
            ),
            (
                "Move and pick",
                fixed(&[("Move", "← → ↑ ↓"), ("Pick 1–9", "Ctrl 1–9"), ("Select several", "Ctrl click"), ("Extend selection", "Shift ← →")]),
            ),
            ("Paste", fixed(&[("Paste", "↵"), ("Paste as plain text", "Shift ↵"), ("Copy only", "Ctrl ↵"), ("Merge selected", "Ctrl M")])),
            ("Clip", fixed(&[("Favourite", "Ctrl S"), ("Pin to front", "Ctrl Shift P"), ("Edit", "Ctrl E"), ("Delete", "Del")])),
            ("Phone and codes", fixed(&[("Open link", "Ctrl O"), ("Send to phone", "Ctrl Shift S"), ("Pair a phone", "Ctrl K")])),
            ("Everything else", rest),
        ];
        let vertical = self.layout() == super::layouts::Layout::Vertical;
        let group = |head: &str, rows: Vec<(String, String)>| {
            div()
                .map(|d| if vertical { d.flex_none().w_full() } else { d.flex_1().min_w_0() })
                .flex()
                .flex_col()
                .child(div().h(px(24.0)).child(sans(12.0, W4, t.ink(t.t3)).child(head.to_string())))
                .children(rows.into_iter().map(|(label, key)| {
                    div()
                        .h(px(26.0))
                        .flex()
                        .items_center()
                        .gap(px(12.0))
                        .border_b_1()
                        .border_color(t.ink(0.08))
                        .child(sans(13.0, W4, t.ink(t.t2)).flex_1().min_w_0().truncate().child(label))
                        .child(sans(13.0, W4, t.fg).flex_none().child(key))
                }))
        };
        let sheet = div()
            .id("sheet")
            .absolute()
            .inset_0()
            .occlude()
            .bg(t.pop)
            .px(px(if vertical { 16.0 } else { 24.0 }))
            .py(px(16.0))
            .flex()
            .flex_col()
            .on_click(cx.listener(|p, _: &ClickEvent, w, cx| p.close_overlay(w, cx)));
        let title = sans(18.0, W6, t.fg).child("Keyboard shortcuts");
        // GPUI lines text up by its boxes: 2 px puts the small text on the title's baseline.
        let intro = sans(12.0, W4, t.ink(t.t3)).when(!vertical, |d| d.pb(px(2.0))).child("Typing always searches. Every other action uses a chord.");
        let close = sans(12.0, W4, t.ink(t.t3)).pb(px(2.0)).child("Esc to close");
        let groups = groups.into_iter().map(|(h, r)| group(h, r));
        if vertical {
            // Docked, the groups are one column, which scrolls if it must.
            return sheet
                .child(div().flex().items_baseline().child(title).child(div().flex_1()).child(close))
                .child(intro.mt(px(4.0)).mb(px(10.0)))
                .child(div().id("sheet-groups").flex_1().min_h_0().overflow_y_scroll().flex().flex_col().gap(px(14.0)).children(groups))
                .into_any_element();
        }
        sheet
            .child(div().flex().items_baseline().child(title).child(div().w(px(14.0))).child(intro.flex_1()).child(close))
            .child(div().h(px(14.0)))
            .child(div().flex_1().min_h_0().flex().items_start().gap(px(32.0)).children(groups))
            .into_any_element()
    }
}

/// The type menu's row `i`: the seven types, then the four dates.
fn type_menu_act(i: usize) -> Act {
    let types = ContentType::CHIP_ORDER.len();
    if i < types { Act::SetType(ContentType::CHIP_ORDER[i]) } else { Act::SetDate(DateToken::ALL[i - types]) }
}
