//! The panel's own screens: edit before paste and colour detail. Port of 0.5's `edit_view.dart`
//! and `colour_detail.dart`.

use gpui_kit::{Rgba, SharedString};
use gpui_kit::component::input::{Position, Textarea, TextareaState};
use unicode_segmentation::UnicodeSegmentation;

use super::*;
use crate::card::app_tile;
use crate::colour::{contrast_grade, contrast_ratio, copy_as, formats, hex_of, shades};
use crate::meta::{app_mark, parse_css_color, relative_time};
use crate::ui::{MONO, mono};

pub(super) struct EditState {
    id: i64,
    clip: Option<ClipDto>,
    /// Made on the first render, which has the window.
    input: Option<Entity<TextareaState>>,
}

impl Panel {
    // ── Edit before paste ──

    /// Ctrl+E, the stage, the menu. Saving makes an edited copy; the original stays. The draft
    /// lives here, so it survives the panel hiding.
    pub(super) fn open_edit(&mut self, id: i64, cx: &mut Context<Self>) {
        let clip = self.clips.iter().find(|c| c.id == id).cloned();
        self.overlay = None;
        self.edit = Some(EditState { id, clip, input: None });
        self.view = View::Edit;
        cx.notify();
    }

    pub(super) fn end_edit(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        self.edit = None;
        self.view = View::List;
        self.search.update(cx, |s, cx| s.focus(window, cx));
        cx.notify();
    }

    fn save_edit(&mut self, paste: bool, window: &mut Window, cx: &mut Context<Self>) {
        let Some(EditState { id, input: Some(input), .. }) = &self.edit else { return };
        let text = input.read(cx).value().to_string();
        let saved = self.db.lock().unwrap().save_edited_clip(*id, &text);
        self.end_edit(window, cx);
        match saved {
            Ok(new_id) => {
                self.refresh(cx);
                self.select(new_id, cx);
                if paste {
                    self.paste(new_id, cx);
                }
            }
            Err(e) => self.show_toast(&format!("Couldn't save: {e}"), true, cx),
        }
    }

    pub(super) fn edit_key(&mut self, key: &str, ctrl: bool, held: bool, window: &mut Window, cx: &mut Context<Self>) -> bool {
        match key {
            "s" if ctrl && !held => self.save_edit(false, window, cx),
            "enter" if ctrl && !held => self.save_edit(true, window, cx),
            _ => return false,
        }
        true
    }

    pub(super) fn render_edit(&mut self, window: &mut Window, cx: &mut Context<Self>) -> AnyElement {
        let t = theme(cx).clone();
        let vertical = self.layout() == super::layouts::Layout::Vertical;
        let Some(edit) = self.edit.as_mut() else { return div().into_any_element() };
        let input = match &edit.input {
            Some(i) => i.clone(),
            None => {
                let text = self
                    .db
                    .lock()
                    .unwrap()
                    .clip_payload(edit.id)
                    .ok()
                    .flatten()
                    .map(|(b, _)| String::from_utf8_lossy(&b).into_owned())
                    .unwrap_or_default();
                // As many rows as the panel leaves the editor; it scrolls past that.
                let height = f32::from(window.viewport_size().height);
                let rows = (((height - 230.0) / 22.0).floor() as usize).max(1);
                let input = cx.new(|cx| TextareaState::new(window, cx).auto_grow(1, rows).soft_wrap(true).default_value(text.clone()));
                // Made mid-render: the panel redraws whenever the editor does (its layout, the
                // caret, the counts).
                cx.observe(&input, |_, _, cx| cx.notify()).detach();
                // The caret at the end (UTF-16 columns).
                let line = text.split('\n').count().saturating_sub(1) as u32;
                let col = text.rsplit('\n').next().unwrap_or("").encode_utf16().count() as u32;
                input.update(cx, |s, cx| s.set_cursor_position(Position::new(line, col), window, cx));
                edit.input = Some(input.clone());
                input
            }
        };
        let clip = edit.clip.clone();
        let value = input.read(cx).value().to_string();
        let lines = value.matches('\n').count() + 1;
        let chars = value.graphemes(true).count();
        let is_mono = clip.as_ref().is_some_and(|c| matches!(c.content_type, ContentType::Code | ContentType::Link));
        let mark = clip.as_ref().filter(|c| c.source_device_name.is_none()).and_then(|c| app_mark(c.source_app.as_deref()));
        let when = clip.as_ref().map(|c| relative_time(c.created_at, self.now)).unwrap_or_default();
        let editor = div()
            .max_w(px(960.0))
            .w_full()
            .min_h_0()
            .flex_shrink(1.0)
            // 14 and 12, of which the text area brings 10 and 8 itself.
            .p(px(4.0))
            .rounded(px(4.0))
            .bg(t.ink(0.04))
            .border_1()
            .border_color(t.sel)
            .font_family(if is_mono { MONO } else { SANS })
            .text_size(px(14.0))
            .line_height(px(22.0))
            .text_color(t.fg)
            .child(Textarea::new(&input).appearance(false).w_full().p_0().text_size(px(14.0)).line_height(px(22.0)));
        let counts = sans(12.0, W4, t.ink(t.t3))
            .flex_none()
            .child(format!("{lines} {} · {chars} characters", if lines == 1 { "line" } else { "lines" }));
        let buttons = div()
            .flex()
            .items_center()
            .child(div().flex_1())
            .child(text_btn("edit-cancel", "Cancel", "Esc", 28.0, Some(Box::new(cx.listener(|p, _: &ClickEvent, w, cx| p.end_edit(w, cx)))), cx))
            .child(div().w(px(4.0)))
            .child(text_btn("edit-save", "Save", "Ctrl S", 28.0, Some(Box::new(cx.listener(|p, _: &ClickEvent, w, cx| p.save_edit(false, w, cx)))), cx))
            .child(div().w(px(8.0)))
            .child(primary_btn("edit-save-paste", "Save & paste", "Ctrl ↵", 28.0, None, cx.listener(|p, _: &ClickEvent, w, cx| p.save_edit(true, w, cx)), cx));
        div()
            .size_full()
            .px(px(20.0))
            .py(px(16.0))
            .flex()
            .flex_col()
            .child(
                div()
                    .flex()
                    .items_center()
                    .when_some(mark, |d, m| d.child(app_tile(&m, 14.0)).child(div().w(px(8.0))))
                    .child(
                        sans(12.0, W4, t.ink(t.t3))
                            .min_w_0()
                            .truncate()
                            .child(format!("{when} · you're editing a copy, and the original stays in history")),
                    ),
            )
            .child(div().h(px(12.0)))
            .child(editor)
            .child(div().h(px(12.0)))
            .child(if vertical {
                // Docked: the counts on their own line, above the buttons.
                div().flex_none().w_full().flex().flex_col().gap(px(8.0)).child(counts).child(buttons)
            } else {
                div().max_w(px(960.0)).w_full().flex().items_center().child(counts).child(buttons.flex_1())
            })
            .into_any_element()
    }

    // ── Colour detail ──

    /// Space, Ctrl+Space, Ctrl+E or Details on a colour. One Clippy can't read says so.
    pub(super) fn open_colour(&mut self, id: i64, cx: &mut Context<Self>) {
        let Some(c) = self.clips.iter().find(|c| c.id == id) else { return };
        if c.content_type != ContentType::Color {
            return;
        }
        if parse_css_color(&c.preview).is_none() {
            return self.show_toast("That isn’t a colour Clippy can read", true, cx);
        }
        self.overlay = None;
        self.colour = Some((id, 0));
        self.view = View::Colour;
        cx.notify();
    }

    pub(super) fn close_colour(&mut self, cx: &mut Context<Self>) {
        self.colour = None;
        self.view = View::List;
        cx.notify();
    }

    fn copy_value(&mut self, name: &str, value: &str, cx: &mut Context<Self>) {
        let _ = clippy_platform::write_text(value);
        self.show_toast(&format!("Copied {name} {value}"), false, cx);
    }

    fn colour_of(&self) -> Option<(i64, usize, Rgba)> {
        let (id, row) = self.colour?;
        let c = self.clips.iter().find(|c| c.id == id)?;
        Some((id, row, parse_css_color(&c.preview)?))
    }

    /// 1–4 copy a format, Enter pastes the colour clip, Ctrl+K opens the palette on it. The
    /// search field is off here, so every other key stops too.
    pub(super) fn colour_key(&mut self, ev: &KeyDownEvent, window: &mut Window, cx: &mut Context<Self>) -> bool {
        let Some((id, _, colour)) = self.colour_of() else { return false };
        let ks = &ev.keystroke;
        let ctrl = ks.modifiers.control;
        match ks.key.as_str() {
            k @ ("1" | "2" | "3" | "4") if !ctrl => {
                let i = k.parse::<usize>().unwrap() - 1;
                let (name, value) = formats(colour)[i].clone();
                self.colour = Some((id, i));
                self.copy_value(name, &value, cx);
            }
            "enter" if !ev.is_held => self.paste(id, cx),
            "k" if ctrl => {
                self.selected = Some(id);
                self.open_palette(window, cx);
            }
            _ => {}
        }
        true
    }

    pub(super) fn render_colour(&mut self, cx: &mut Context<Self>) -> AnyElement {
        let t = theme(cx).clone();
        let Some((id, row, colour)) = self.colour_of() else { return div().into_any_element() };
        let clip = self.clips.iter().find(|c| c.id == id).cloned().unwrap();
        // Docked: the four parts stack and scroll down the column, the swatch across it.
        let vertical = self.layout() == super::layouts::Layout::Vertical;
        let fmts = formats(colour);
        let label = |s: &str, h: f32| div().h(px(h)).flex().items_center().child(sans(12.0, W4, t.ink(t.t3)).child(s.to_string()));
        let white = gpui_kit::rgb(0xFFFFFF);
        let ink_dark = gpui_kit::rgb(0x16161F);
        let on_swatch = if contrast_ratio(colour, white) >= contrast_ratio(colour, ink_dark) { white } else { ink_dark };
        let mark = app_mark(clip.source_app.as_deref());
        let source = clip.source_device_name.clone().or_else(|| mark.map(|m| m.name));
        let when = relative_time(clip.created_at, self.now);
        let from: Vec<String> = source.map(|s| format!("from {s}")).into_iter().chain([when]).collect();

        // 1. The swatch, with the HEX and where it came from.
        let swatch = div()
            .map(|d| if vertical { d.w_full().h(px(140.0)) } else { d.w(px(220.0)).h(px(256.0)) })
            .flex_none()
            .p(px(14.0))
            .rounded(px(4.0))
            .bg(colour)
            .flex()
            .flex_col()
            .justify_end()
            .child(mono(18.0, W6, on_swatch).child(hex_of(colour)))
            .child(sans(12.0, W4, alpha(on_swatch, 0.72)).child(from.join(" · ")));

        // 2. Formats.
        let mut format_rows = vec![label("Formats · press 1–4 to copy", 24.0).into_any_element()];
        for (i, (name, value)) in fmts.iter().cloned().enumerate() {
            let sel = i == row;
            let (shade, faint) = (t.ink(t.sf), t.ink(0.04));
            format_rows.push(
                div()
                    .id(("format", i))
                    .h(px(40.0))
                    .px(px(10.0))
                    .flex()
                    .items_center()
                    .rounded(px(4.0))
                    .border_1()
                    .border_color(if sel { t.sel } else { gpui_kit::rgba(0x00000000) })
                    .when(sel, |d| d.bg(shade))
                    .cursor_pointer()
                    .hover(move |s| if sel { s } else { s.bg(faint) })
                    .child(sans(12.0, W4, t.ink(t.t3)).w(px(12.0)).flex_none().child((i + 1).to_string()))
                    .child(div().w(px(12.0)))
                    .child(sans(12.0, W4, t.ink(t.t3)).w(px(56.0)).flex_none().child(name))
                    .child(div().w(px(12.0)))
                    .child(mono(14.0, W4, if sel { t.fg } else { t.ink(t.t2) }).flex_1().min_w_0().truncate().child(value.clone()))
                    .on_click(cx.listener(move |p, _: &ClickEvent, _, cx| {
                        p.colour = Some((id, i));
                        p.copy_value(name, &value, cx);
                    }))
                    .into_any_element(),
            );
        }
        let format_list = div().map(|d| if vertical { d.w_full() } else { d.w(px(320.0)) }).flex_none().flex().flex_col().children(format_rows);

        // 3. Shades and contrast.
        let shade_row = div().flex().gap(px(4.0)).children(shades(colour).into_iter().enumerate().map(|(i, (s, me))| {
            let hex = hex_of(s);
            div()
                .id(("shade", i))
                .relative()
                .size(px(32.0))
                .rounded(px(4.0))
                .bg(s)
                .cursor_pointer()
                .when(me, |d| d.child(div().absolute().top(px(-3.0)).left(px(-3.0)).size(px(38.0)).rounded(px(6.0)).border_1().border_color(t.sel)))
                .on_click(cx.listener(move |p, _: &ClickEvent, _, cx| p.copy_value("HEX", &hex, cx)))
        }));
        let tile = |name: &str, bg: Rgba, fg: Rgba| {
            let r = contrast_ratio(colour, bg);
            div()
                .w(px(168.0))
                .h(px(72.0))
                .px(px(12.0))
                .rounded(px(4.0))
                .bg(bg)
                .border_1()
                .border_color(t.ink(t.hl))
                .flex()
                .flex_col()
                .justify_center()
                .child(sans(20.0, W6, colour).line_height(px(24.0)).child("Aa"))
                .child(sans(12.0, W4, fg).line_height(px(16.0)).line_clamp(2).text_ellipsis().child(format!("{name} · {r:.1}:1 · {}", contrast_grade(r))))
        };
        let shades_contrast = div()
            .flex_none()
            .flex()
            .flex_col()
            .child(label("Shades", 18.0))
            .child(div().h(px(6.0)))
            .child(shade_row)
            .child(div().h(px(12.0)))
            .child(label("Contrast", 18.0))
            .child(div().h(px(6.0)))
            .child(
                div()
                    .flex()
                    .gap(px(8.0))
                    .child(tile("On black", gpui_kit::rgb(0x000000), gpui_kit::rgb(0xECECF1)))
                    .child(tile("On white", white, gpui_kit::rgb(0x222222))),
            );

        // 4. Copy as.
        let copy_rows = copy_as(colour).into_iter().enumerate().map(|(i, (name, value))| {
            let (fg, t2) = (t.fg, t.ink(t.t2));
            let group: SharedString = format!("copy-as-{i}").into();
            div()
                .id(("copy-as", i))
                .group(group.clone())
                .h(px(34.0))
                .flex()
                .items_center()
                .cursor_pointer()
                .child(sans(12.0, W4, t.ink(t.t3)).w(px(64.0)).flex_none().child(name))
                .child(mono(13.0, W4, t2).flex_1().min_w_0().truncate().group_hover(group, move |s| s.text_color(fg)).child(value.clone()))
                .on_click(cx.listener(move |p, _: &ClickEvent, _, cx| p.copy_value(name, &value, cx)))
        });
        let copy_list = div().map(|d| if vertical { d.w_full() } else { d.w(px(360.0)) }).flex_none().flex().flex_col().child(label("Copy as", 18.0)).children(copy_rows).child(
            // As wide as its label.
            div().mt(px(8.0)).flex().child(text_btn(
                "pick-another",
                "Pick another",
                "",
                28.0,
                Some(Box::new(cx.listener(|p, _: &ClickEvent, w, cx| p.pick_from_panel(w, cx)))),
                cx,
            )),
        );

        let parts = [swatch, format_list, shades_contrast, copy_list];
        // Its own id each way, so docking starts at the top.
        if vertical {
            return div()
                .id("colour-detail-column")
                .size_full()
                .overflow_y_scroll()
                .flex()
                .flex_col()
                .gap(px(16.0))
                .px(px(16.0))
                .pt(px(12.0))
                .pb(px(16.0))
                .children(parts)
                .into_any_element();
        }
        div()
            .id("colour-detail")
            .size_full()
            .overflow_x_scroll()
            .flex()
            .items_start()
            // In the middle when there's room for it all.
            .child(div().flex_none().min_w_full().px(px(20.0)).py(px(16.0)).flex().items_start().justify_center().gap(px(32.0)).children(parts))
            .into_any_element()
    }
}
