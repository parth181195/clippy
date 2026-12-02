//! Manage codes: rename (F2), pin (Ctrl Shift P), reorder (Alt ↑/↓), delete (Del, then Del or
//! Enter). Port of 0.5's `codes/manage_view.dart`. The list re-reads the store after every change.

use clippy_core::codes::{self, CodeEntry};
use clippy_core::otp::OtpKind;
use gpui_kit::{ElementId, rgb};

use super::*;
use super::layouts::Layout;
use crate::ui::glyph_filled;

const ROW_H: f32 = 36.0;

#[derive(Default)]
pub(super) struct ManageUi {
    selected: Option<i64>,
    renaming: Option<i64>,
    rename_input: Option<Entity<InputState>>,
    confirming: Option<i64>,
    /// Del with no key to read codes: every card reads as broken, and good codes mustn't be
    /// deleted for it.
    blocked: bool,
    scroll: ScrollHandle,
}

fn kind_label(e: &CodeEntry) -> String {
    match e.kind {
        OtpKind::Totp => format!("TOTP · {}s", e.period),
        OtpKind::Hotp => "HOTP".into(),
        OtpKind::Steam => "Steam".into(),
    }
}

impl Panel {
    fn manage_list(&self) -> Vec<CodeEntry> {
        codes::list(&self.db.lock().unwrap()).unwrap_or_default()
    }

    fn manage_index(&self, l: &[CodeEntry]) -> usize {
        l.iter().position(|e| Some(e.id) == self.codes_ui.manage.selected).unwrap_or(0)
    }

    fn manage_select(&mut self, l: &[CodeEntry], i: isize, cx: &mut Context<Self>) {
        if l.is_empty() {
            return;
        }
        let i = i.clamp(0, l.len() as isize - 1) as usize;
        let m = &mut self.codes_ui.manage;
        m.selected = Some(l[i].id);
        m.confirming = None;
        m.scroll.scroll_to_item(i);
        cx.notify();
    }

    fn manage_start_rename(&mut self, e: &CodeEntry, window: &mut Window, cx: &mut Context<Self>) {
        let issuer = e.issuer.clone();
        let input = cx.new(|cx| InputState::new(window, cx).default_value(issuer));
        cx.subscribe_in(&input, window, |p: &mut Panel, _, ev: &InputEvent, w, cx| match ev {
            InputEvent::PressEnter { .. } => p.manage_save_rename(w, cx),
            // Leaving the field saves, unless Esc already dropped the rename.
            InputEvent::Blur => p.manage_save_rename(w, cx),
            _ => {}
        })
        .detach();
        input.update(cx, |s, cx| {
            s.focus(window, cx);
            s.select_all(window, cx);
        });
        let m = &mut self.codes_ui.manage;
        m.renaming = Some(e.id);
        m.rename_input = Some(input);
        m.confirming = None;
        cx.notify();
    }

    fn manage_save_rename(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let m = &mut self.codes_ui.manage;
        let (Some(id), Some(input)) = (m.renaming.take(), m.rename_input.take()) else { return };
        let name = input.read(cx).value().to_string();
        let _ = codes::rename(&self.db.lock().unwrap(), id, &name);
        window.focus(&self.focus, cx);
        cx.notify();
    }

    /// Swaps with the neighbour in the same group: pinned codes stay first.
    fn manage_move(&mut self, l: &[CodeEntry], by: isize, cx: &mut Context<Self>) {
        let i = self.manage_index(l);
        let j = i as isize + by;
        if l.is_empty() || j < 0 || j as usize >= l.len() || l[j as usize].pinned != l[i].pinned {
            return;
        }
        let j = j as usize;
        let mut ids: Vec<i64> = l.iter().map(|e| e.id).collect();
        ids.swap(i, j);
        self.codes_ui.manage.selected = Some(l[i].id); // the moved code stays selected
        let _ = codes::reorder(&mut self.db.lock().unwrap(), &ids);
        self.codes_ui.manage.scroll.scroll_to_item(j);
        cx.notify();
    }

    fn manage_delete(&mut self, e: &CodeEntry, l: &[CodeEntry], cx: &mut Context<Self>) {
        let i = self.manage_index(l);
        let _ = codes::delete(&self.db.lock().unwrap(), e.id);
        let rest = self.manage_list();
        let m = &mut self.codes_ui.manage;
        m.confirming = None;
        m.selected = (!rest.is_empty()).then(|| rest[i.min(rest.len() - 1)].id);
        cx.notify();
    }

    /// Keys on Manage. True when handled.
    pub(super) fn manage_key(&mut self, ev: &KeyDownEvent, window: &mut Window, cx: &mut Context<Self>) -> bool {
        let ks = &ev.keystroke;
        let key = ks.key.as_str();
        let (ctrl, shift, alt) = (ks.modifiers.control, ks.modifiers.shift, ks.modifiers.alt);
        // Only the arrows repeat: a held Del would alternate ask and delete.
        let arrow = matches!(key, "up" | "down");
        if ev.is_held && !arrow {
            return true;
        }
        if key == "escape" {
            let m = &mut self.codes_ui.manage;
            if m.renaming.is_some() {
                m.renaming = None;
                m.rename_input = None;
                window.focus(&self.focus, cx);
            } else if m.confirming.is_some() || m.blocked {
                m.confirming = None;
                m.blocked = false;
            } else {
                self.codes_ui.manage = ManageUi::default();
                self.close_codes_screen(window, cx);
                return true;
            }
            cx.notify();
            return true;
        }
        // Every other key belongs to the rename field while it's open.
        if self.codes_ui.manage.renaming.is_some() {
            return false;
        }
        let from_settings = self.codes_ui.from_settings;
        if ctrl && shift && key == "a" {
            self.open_codes_screen(View::CodesAdd, from_settings, window, cx);
            return true;
        }
        if ctrl && shift && key == "o" {
            self.open_codes_screen(View::CodesImport, from_settings, window, cx);
            return true;
        }
        let l = self.manage_list();
        if l.is_empty() {
            return true;
        }
        let i = self.manage_index(&l);
        let sel = l[i].clone();
        if self.codes_ui.manage.confirming.is_some() {
            if matches!(key, "delete" | "enter") {
                self.manage_delete(&sel, &l, cx);
            } else {
                self.codes_ui.manage.confirming = None;
                cx.notify();
            }
            return true;
        }
        match key {
            "up" | "down" if alt => self.manage_move(&l, if key == "up" { -1 } else { 1 }, cx),
            "up" | "down" => self.manage_select(&l, i as isize + if key == "up" { -1 } else { 1 }, cx),
            "f2" => self.manage_start_rename(&sel, window, cx),
            "delete" => {
                let available = self.cipher.as_ref().is_some_and(|c| c.available());
                let m = &mut self.codes_ui.manage;
                if available {
                    m.confirming = Some(sel.id);
                } else {
                    m.blocked = true;
                }
                cx.notify();
            }
            "p" if ctrl && shift => {
                let _ = codes::set_pinned(&self.db.lock().unwrap(), sel.id, !sel.pinned);
                cx.notify();
            }
            _ => {}
        }
        true
    }

    pub(super) fn render_manage(&mut self, window: &mut Window, cx: &mut Context<Self>) -> AnyElement {
        let t = theme(cx).clone();
        let l = self.manage_list();
        let i = self.manage_index(&l);
        let m = &self.codes_ui.manage;
        let confirming = l.iter().find(|e| Some(e.id) == m.confirming).cloned();
        let banner = if m.blocked {
            let problem = self.cipher.as_ref().map_or("Codes aren’t available on this computer.".to_string(), |c| c.problem());
            Some(format!("{problem} Codes can’t be deleted until then."))
        } else {
            confirming.map(|c| format!("Delete {}? Press Del or Enter again.", c.issuer))
        };
        let (renaming, rename_input, scroll) = (m.renaming, m.rename_input.clone(), m.scroll.clone());
        let from_settings = self.codes_ui.from_settings;
        let vertical = self.layout() == Layout::Vertical;
        let command = |p: &Panel, id: &'static str, label: &'static str, keys: &'static str, view: Option<View>, cx: &mut Context<Self>| {
            let _ = p;
            let hover = t.ink(0.06);
            div()
                .id(id)
                .h(px(24.0))
                .px(px(4.0))
                .flex()
                .items_center()
                .rounded(px(4.0))
                .when_some(view, |d, v| {
                    d.cursor_pointer()
                        .hover(move |s| s.bg(hover))
                        .on_click(cx.listener(move |p, _: &ClickEvent, w, cx| p.open_codes_screen(v, from_settings, w, cx)))
                })
                .when(vertical, |d| d.h(px(22.0)).gap(px(6.0)))
                .child(sans(12.0, if view.is_some() { W5 } else { W4 }, if view.is_some() { t.fg } else { t.ink(t.t2) }).when(!vertical, |d| d.flex_1()).truncate().child(label))
                .child(sans(11.0, W4, t.ink(t.t3)).child(keys))
        };
        let commands = vec![
            command(self, "manage-add", "Add", "Ctrl Shift A", Some(View::CodesAdd), cx),
            command(self, "manage-import", "Import", "Ctrl Shift O", Some(View::CodesImport), cx),
            command(self, "manage-rename", "Rename", "F2", None, cx),
            command(self, "manage-pin", "Pin", "Ctrl Shift P", None, cx),
            command(self, "manage-move", "Move", "Alt ↑↓", None, cx),
            command(self, "manage-delete", "Delete", "Del", None, cx),
            command(self, "manage-back", "Back", "Esc", None, cx),
        ];
        let title = sans(14.0, W6, t.fg).truncate().child("Manage codes");
        let count = sans(12.0, W4, t.ink(t.t3)).child(format!("{} {}", l.len(), if l.len() == 1 { "code" } else { "codes" }));
        let side = div().flex_none().border_color(t.ink(t.hl)).flex().flex_col().pl(px(16.0)).pr(px(12.0));
        // Docked, the commands wrap along the top instead.
        let side = if vertical {
            side.pt(px(12.0))
                .pb(px(10.0))
                .border_b_1()
                .child(div().flex().items_baseline().gap(px(10.0)).child(title).child(count))
                .child(div().h(px(8.0)))
                .child(div().flex().flex_wrap().gap_x(px(6.0)).gap_y(px(2.0)).children(commands))
        } else {
            side.w(px(220.0))
                .pt(px(14.0))
                .pb(px(12.0))
                .border_r_1()
                .child(title)
                .child(div().h(px(4.0)))
                .child(count)
                .child(div().h(px(12.0)))
                .children(commands)
        };
        let soft = t.ink(t.t3);
        let rows: Vec<AnyElement> = l
            .iter()
            .enumerate()
            .map(|(n, e)| {
                let selected = n == i;
                let id = e.id;
                let entry = e.clone();
                let name: AnyElement = if renaming == Some(id)
                    && let Some(input) = rename_input.clone()
                {
                    div()
                        .flex_1()
                        .h(px(26.0))
                        .px(px(6.0))
                        .flex()
                        .items_center()
                        .rounded(px(4.0))
                        .bg(t.ink(0.06))
                        .border_1()
                        .border_color(t.ring)
                        .text_size(px(13.0))
                        .text_color(t.fg)
                        .child(Input::new(&input).appearance(false).w_full())
                        .into_any_element()
                } else {
                    div()
                        .flex_1()
                        .min_w_0()
                        .flex()
                        .items_baseline()
                        .gap(px(8.0))
                        .overflow_hidden()
                        .child(sans(13.0, W5, t.fg).flex_none().child(e.issuer.clone()))
                        .when(!e.account.is_empty(), |d| d.child(sans(12.0, W4, soft).truncate().child(e.account.clone())))
                        .when(!e.tags.is_empty(), |d| d.child(sans(11.0, W4, soft).truncate().child(e.tags.join(" · "))))
                        .into_any_element()
                };
                div()
                    .id(ElementId::Name(format!("manage-row-{id}").into()))
                    .h(px(ROW_H))
                    .mx(px(8.0))
                    .px(px(8.0))
                    .flex()
                    .items_center()
                    .rounded(px(4.0))
                    .when(selected, |d| d.bg(t.sel))
                    .on_click(cx.listener(move |p, ev: &ClickEvent, w, cx| {
                        let m = &mut p.codes_ui.manage;
                        m.selected = Some(id);
                        m.confirming = None;
                        if ev.click_count() >= 2 {
                            p.manage_start_rename(&entry, w, cx);
                        }
                        cx.notify();
                    }))
                    .child(
                        div()
                            .size(px(20.0))
                            .flex_none()
                            .flex()
                            .items_center()
                            .justify_center()
                            .rounded(px(4.0))
                            .bg(super::codes_tab::issuer_colour(&e.issuer))
                            .child(sans(11.0, W6, rgb(0xFFFFFF)).child(e.issuer.chars().next().map_or("?".into(), |c| c.to_uppercase().to_string()))),
                    )
                    .child(div().w(px(10.0)))
                    .child(name)
                    .child(div().w(px(10.0)))
                    .when(e.pinned, |d| d.child(glyph_filled("pin", 12.0, soft)).child(div().w(px(8.0))))
                    .child(sans(11.0, W4, soft).w(px(80.0)).flex_none().text_right().child(kind_label(e)))
                    .into_any_element()
            })
            .collect();
        let _ = window;
        let list = div()
            .flex_1()
            .min_w_0()
            .min_h_0()
            .flex()
            .flex_col()
            .when_some(banner, |d, b| {
                d.child(div().h(px(34.0)).flex_none().px(px(16.0)).flex().items_center().bg(t.ink(0.06)).child(sans(13.0, W4, t.warnt).truncate().child(b)))
            })
            .child(if l.is_empty() {
                div().flex_1().flex().items_center().justify_center().child(sans(13.0, W4, soft).child("No codes")).into_any_element()
            } else {
                div().id("manage-list").flex_1().min_h_0().overflow_y_scroll().track_scroll(&scroll).py(px(6.0)).flex().flex_col().children(rows).into_any_element()
            });
        div().size_full().flex().when(vertical, |d| d.flex_col()).child(side).child(list).into_any_element()
    }
}
