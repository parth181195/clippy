//! Panel v2's other layouts (design extract §3.3, §3.12): Mosaic, Sectioned, Spotlight, and the
//! column the panel becomes docked left or right. Port of 0.5's `layouts/*.dart`.

use clippy_core::model::{ClipDto, ContentType};
use gpui_kit::{ElementId, Rgba, img, rgb};
use unicode_segmentation::UnicodeSegmentation;

use super::*;
use crate::card::{app_tile, code_line, highlighted, initial, masked_secret, split_lines};
use crate::meta::{app_mark, file_label, parse_css_color, relative_time, split_url};
use crate::mosaic::{self, MosaicLayout};
use crate::ui::{MONO, glyph_filled, mono};

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Layout {
    Cards,
    Mosaic,
    Sectioned,
    Spotlight,
    Vertical,
}

/// Spotlight's list and info widths.
const SPOTLIGHT_LIST: f32 = 520.0;
const SPOTLIGHT_INFO: f32 = 380.0;
/// What the capsule adds under the column's selected row.
const CAPSULE: f32 = 26.0;
/// Column labels middle-truncate to this many characters.
const VERTICAL_BUDGET: usize = 40;

fn list_row_height(d: Density) -> f32 {
    match d {
        Density::Compact => 28.0,
        Density::Comfortable => 32.0,
        Density::Spacious => 40.0,
    }
}

/// `mid(s, n)`: the first ⌈(n−1)/2⌉ characters, "…", then the last ones, so a URL keeps its
/// domain and its last segment.
pub fn middle_truncate(s: &str, n: usize) -> String {
    let chars: Vec<&str> = s.graphemes(true).collect();
    if chars.len() <= n || n < 3 {
        return s.to_string();
    }
    let lead = (n - 1).div_ceil(2);
    let trail = n - 1 - lead;
    format!("{}…{}", chars[..lead].concat(), chars[chars.len() - trail..].concat())
}

/// A Sectioned row's budget: with colW = (w − 32 − 72) / 4, floor((colW − 150) / 7.4).
fn sectioned_budget(panel_width: f32) -> usize {
    (((panel_width - 32.0 - 72.0) / 4.0 - 150.0) / 7.4).floor().max(3.0) as usize
}

/// A list row's options.
struct RowOpts {
    capsule: bool,
    budget: Option<usize>,
    middle_text: bool,
    show_source: bool,
    height: f32,
}

impl Panel {
    /// The layout the panel uses: the chosen one, or the column whenever it's docked left or right.
    /// `docked` is where the window was placed when it was last shown, so a new position applies
    /// when the panel next opens.
    pub(super) fn layout(&self) -> Layout {
        // Screenshots of each layout without changing the saved setting.
        let dev = crate::profile::dev_var("CLIPPY_DEV_LAYOUT");
        let at = self.docked.as_deref().unwrap_or(&self.settings.panel_position);
        if let Some(l) = dev.as_deref() {
            return match l {
                "mosaic" => Layout::Mosaic,
                "sectioned" => Layout::Sectioned,
                "spotlight" => Layout::Spotlight,
                "vertical" => Layout::Vertical,
                _ => Layout::Cards,
            };
        }
        if at == "left" || at == "right" {
            return Layout::Vertical;
        }
        match self.settings.layout.as_str() {
            "mosaic" => Layout::Mosaic,
            "sectioned" => Layout::Sectioned,
            "spotlight" => Layout::Spotlight,
            _ => Layout::Cards,
        }
    }

    /// Clicks on a clip in any layout: Ctrl toggles it in the multi-selection, Shift adds the
    /// range, a plain click selects it; a right-click opens its menu there.
    fn clip_hit(&self, id: i64, item: impl IntoElement, cx: &mut Context<Self>) -> Stateful<Div> {
        div()
            .id(("clip", id as usize))
            .role(gpui_kit::Role::ListItem)
            .aria_label(self.spoken(id))
            .aria_selected(self.selected == Some(id))
            .on_click(cx.listener(move |p, ev: &ClickEvent, _, cx| {
                let m = ev.modifiers();
                p.click_clip(id, m.control || m.platform, m.shift, cx);
            }))
            .on_mouse_down(
                gpui_kit::MouseButton::Right,
                cx.listener(move |p, ev: &gpui_kit::MouseDownEvent, _, cx| {
                    cx.stop_propagation();
                    p.open_context(id, (f32::from(ev.position.x), f32::from(ev.position.y)), cx);
                }),
            )
            .child(item)
    }

    /// The selected index after a selection change, once: the layouts scroll to it.
    fn take_reveal(&mut self) -> Option<usize> {
        if self.revealed_for == self.selected {
            return None;
        }
        self.revealed_for = self.selected;
        self.selected.and_then(|id| self.index_of(id))
    }

    // ── Mosaic ──

    /// Two rows of cards packed densely, scrolled sideways. No stage: the selected card gets the
    /// ring, its hover bar and, for an image, its size in the band.
    pub(super) fn render_mosaic(&mut self, window: &mut Window, cx: &mut Context<Self>) -> AnyElement {
        let t = theme(cx).clone();
        let panel_width = f32::from(window.viewport_size().width);
        let density = Density::parse(&self.settings.density);
        let short = self.incognito.is_active();
        let (card_h, tall_h) = mosaic::heights(short);
        let layout = MosaicLayout::compute(&self.clips, density, 16.0, short);
        let multi = self.multi();
        let selected = if multi { None } else { self.selected.and_then(|id| self.index_of(id)) };
        let chosen = self.chosen();
        let clips = self.clips.clone();
        let query = self.query.clone();
        if let Some(i) = self.take_reveal() {
            let offset = -f32::from(self.scroll.offset().x);
            let to = layout.reveal(i, panel_width, offset);
            if (to - offset).abs() > 0.5 {
                self.scroll.set_offset(point(px(-to), px(0.0)));
            }
        }
        let max = (layout.extent - panel_width).max(0.0);
        let view = (-f32::from(self.scroll.offset().x)).clamp(0.0, max);
        let off = |col: &mosaic::Column| !near(col.left, col.width, view, panel_width);
        if self.pointer_on.and_then(|id| self.index_of(id)).and_then(|i| layout.column_of(i)).is_some_and(|k| off(&layout.columns[k])) {
            self.pointer_on = None;
        }
        let mut columns: Vec<AnyElement> = Vec::new();
        for col in &layout.columns {
            if col.divider {
                columns.push(div().w(px(1.0)).mx(px(6.0)).my(px(24.0)).flex_none().self_stretch().bg(t.ink(t.hl)).into_any_element());
                continue;
            }
            if off(col) {
                columns.push(div().w(px(col.width)).flex_none().into_any_element());
                continue;
            }
            let mut cards: Vec<AnyElement> = Vec::new();
            for (k, &i) in col.items.iter().enumerate() {
                let c = &clips[i];
                let height = if mosaic::tall(c) { tall_h } else { card_h };
                let masked = self.is_masked(c);
                let order = chosen.iter().position(|&x| x == c.id).map(|p| p + 1);
                let is_sel = Some(i) == selected;
                let thumb = self.thumbnail(c);
                let favicon = self.favicon(c);
                let size = if is_sel && c.content_type == ContentType::Image { self.db.lock().unwrap().image_size(c.id) } else { None };
                let b = BodyInput { clip: c, query: &query, width: col.width, height: height - mosaic::BAND, emoji_size: 44.0, masked, thumbnail: thumb, favicon };
                let hint = (i < 9 && !is_sel && self.pointer_on != Some(c.id)).then_some(i + 1);
                let group: gpui_kit::SharedString = format!("card-{}", c.id).into();
                let bar = (!multi && order.is_none()).then(|| self.hover_bar(c, cx));
                let card = div()
                    .relative()
                    .w(px(col.width))
                    .h(px(height))
                    .group(group.clone())
                    .child(card_shell(group.clone(), band(c, hint, self.now, mosaic::BAND, size, &t), body(&b, &t), &t))
                    .when(order.is_some() || is_sel, |d| d.child(chosen_ring(t.ring, 8.0)))
                    .when_some(bar, |d, bar| {
                        let shell = div().absolute().right(px(8.0)).bottom(px(8.0)).child(bar);
                        d.child(if is_sel { shell } else { shell.invisible().group_hover(group.clone(), |s| s.visible()) })
                    })
                    .when_some(order, |d, n| d.child(order_badge(n, &t)));
                if k > 0 {
                    cards.push(div().h(px(mosaic::GAP)).into_any_element());
                }
                let id = c.id;
                let hit = self.clip_hit(id, card, cx).on_hover(cx.listener(move |p, over: &bool, _, cx| p.pointer(id, *over, cx)));
                cards.push(hit.into_any_element());
            }
            columns.push(div().w(px(col.width)).flex_none().flex().flex_col().children(cards).into_any_element());
        }
        let thumb = Self::strip_thumb(-f32::from(self.scroll.offset().x), max, panel_width, &t);
        let scroll = self.scroll.clone();
        let cards = div()
            .id("mosaic")
            .size_full()
            .flex()
            .items_start()
            .gap(px(mosaic::GAP))
            .px(px(16.0))
            .pt(px(4.0))
            .pb(px(12.0))
            .overflow_x_scroll()
            .track_scroll(&self.scroll)
            .on_scroll(cx.listener(move |_p, ev: &ScrollEvent, window, cx| {
                let d = ev.delta.pixel_delta(window.line_height());
                if f32::from(d.x) == 0.0 && f32::from(d.y) != 0.0 {
                    let cur = scroll.offset();
                    scroll.set_offset(point(px((f32::from(cur.x) + f32::from(d.y) * 2.0).clamp(-max, 0.0)), cur.y));
                    cx.notify();
                }
            }))
            .children(columns);
        div().relative().size_full().child(cards).children(thumb).into_any_element()
    }

    // ── List rows (Sectioned, Spotlight, the column) ──

    fn row_label(c: &ClipDto, o: &RowOpts) -> String {
        let raw = match c.content_type {
            // The first line with words in it: a lone `{` says nothing.
            ContentType::Code => {
                let lines: Vec<&str> = split_lines(&c.preview).into_iter().map(str::trim).filter(|l| !l.is_empty()).collect();
                lines.iter().find(|l| l.chars().any(char::is_alphanumeric)).or(lines.first()).map_or(String::new(), |l| l.to_string())
            }
            // The real domain beside the page's own title, which could say anything.
            ContentType::Link => match (&c.preview_title, split_url(&c.preview)) {
                (Some(title), u) => format!("{title} · {}", u.map_or(c.preview.clone(), |(d, _)| d)),
                (None, Some((d, p))) => format!("{d}{p}"),
                (None, None) => c.preview.clone(),
            },
            _ => c.preview.split_whitespace().collect::<Vec<_>>().join(" "),
        };
        match o.budget {
            Some(b) if !(c.content_type == ContentType::Text && !o.middle_text) => middle_truncate(&raw, b),
            _ => raw,
        }
    }

    fn row_leading(&mut self, c: &ClipDto, selected: bool, ink: Rgba, t: &Theme) -> AnyElement {
        let soft = alpha(ink, 0.62);
        let tile = if selected { alpha(t.stagefg, 0.14) } else { t.ink(0.12) };
        match c.content_type {
            ContentType::Link => {
                let domain = split_url(&c.preview).map_or(c.preview.clone(), |(d, _)| d);
                let letter = initial(&domain);
                match self.favicon(c) {
                    Some(f) => div().size(px(18.0)).rounded(px(4.0)).overflow_hidden().child(img(f.image).size_full()).into_any_element(),
                    None => div()
                        .size(px(18.0))
                        .flex()
                        .items_center()
                        .justify_center()
                        .rounded(px(4.0))
                        .bg(tile)
                        .child(sans(11.0, W6, alpha(ink, 0.85)).child(letter))
                        .into_any_element(),
                }
            }
            ContentType::Image => match self.thumbnail(c) {
                Some(th) => div()
                    .size(px(20.0))
                    .rounded(px(2.0))
                    .overflow_hidden()
                    .bg(t.ink(0.06))
                    .child(crate::ui::fitted(th.image))
                    .into_any_element(),
                None => div().w(px(10.0)).h(px(20.0)).bg(t.ink(0.06)).into_any_element(),
            },
            ContentType::Color => {
                div().size(px(12.0)).rounded_full().bg(parse_css_color(&c.preview).unwrap_or(t.ink(0.3))).into_any_element()
            }
            ContentType::Emoji => div().text_size(px(15.0)).child(c.preview.trim().graphemes(true).next().unwrap_or_default().to_string()).into_any_element(),
            ContentType::File => glyph("file", 14.0, soft).into_any_element(),
            ContentType::Code => {
                let first = c.preview.trim_start();
                mono(11.0, W4, soft).child(if first.starts_with('{') || first.starts_with('[') { "{}" } else { ">_" }).into_any_element()
            }
            ContentType::Text => mono(11.0, W4, soft).child("Aa").into_any_element(),
        }
    }

    /// A clip's size for the capsule and Spotlight's info: bytes for images and files,
    /// otherwise characters (a long text counted from its content).
    fn clip_size(&self, c: &ClipDto) -> String {
        match c.content_type {
            ContentType::Image | ContentType::File => {
                file_label(c.byte_size, &c.mime, &c.preview).split(" · ").next().unwrap_or_default().to_string()
            }
            _ => {
                let count = |s: &str| s.graphemes(true).count();
                // A preview stops at 280 (UTF-16 units, and never half of a pair).
                let n = if c.preview.encode_utf16().count() >= 279 {
                    let payload = self.db.lock().unwrap().clip_payload(c.id).ok().flatten();
                    payload.map_or(count(&c.preview), |(b, _)| count(&String::from_utf8_lossy(&b)))
                } else {
                    count(&c.preview)
                };
                if n == 1 { "1 character".into() } else { format!("{n} characters") }
            }
        }
    }

    /// A clip as one row: the leading slot, the label, the star, the source and the time.
    fn list_row(&mut self, c: &ClipDto, o: &RowOpts, cx: &mut Context<Self>) -> AnyElement {
        let t = theme(cx).clone();
        let multi = self.multi();
        let selected = !multi && self.selected == Some(c.id);
        let order = self.chosen().iter().position(|&x| x == c.id).map(|p| p + 1);
        let ink = if selected { t.stagefg } else { t.fg };
        let soft = if selected { alpha(t.stagefg, 0.7) } else { t.ink(t.t3) };
        let masked = self.is_masked(c);
        let phone = c.source_device_name.clone();
        let mark = if phone.is_none() { app_mark(c.source_app.as_deref()) } else { None };
        let is_mono = !masked && matches!(c.content_type, ContentType::Code | ContentType::Color);
        let label_ink = if masked { if selected { soft } else { t.ink(t.t3) } } else if selected { ink } else { t.ink(t.t2) };
        let leading: AnyElement = if masked { mono(11.0, W4, soft).child("••").into_any_element() } else { self.row_leading(c, selected, ink, &t) };
        let label: AnyElement = if masked {
            sans(14.0, W4, label_ink).truncate().child("Hidden · Ctrl U to reveal").into_any_element()
        } else {
            div()
                .font_family(if is_mono { MONO } else { SANS })
                .text_size(px(if is_mono { 13.0 } else { 14.0 }))
                .text_color(label_ink)
                .truncate()
                .child(highlighted(&Self::row_label(c, o), &self.query, ink))
                .into_any_element()
        };
        let line = div()
            .h(px(o.height))
            .flex()
            .items_center()
            .child(div().size(px(20.0)).flex_none().flex().items_center().justify_center().child(leading))
            .child(div().w(px(10.0)))
            .child(div().flex_1().min_w_0().child(label))
            .when(c.is_favorite, |d| d.child(div().w(px(8.0))).child(glyph_filled("star", 12.0, ink)))
            .when_some(order, |d, n| {
                d.child(div().w(px(8.0))).child(
                    div()
                        .size(px(18.0))
                        .flex_none()
                        .flex()
                        .items_center()
                        .justify_center()
                        .rounded(px(4.0))
                        .bg(t.ring)
                        .child(sans(11.0, W6, t.bg).child(n.to_string())),
                )
            })
            .child(div().w(px(10.0)))
            .when(o.show_source, |d| {
                d.child(div().w(px(16.0)).flex_none().flex().justify_center().children(match (&mark, &phone) {
                    (Some(m), _) => Some(app_tile(m, 14.0).into_any_element()),
                    (None, Some(_)) => Some(glyph("phone", 12.0, alpha(ink, 0.62)).into_any_element()),
                    _ => None,
                }))
            })
            .child(sans(12.0, W4, soft).w(px(72.0)).flex_none().text_right().child(relative_time(c.created_at, self.now)));
        let capsule = (o.capsule && selected).then(|| {
            let source = mark.as_ref().map(|m| m.name.clone()).or(phone.clone());
            let text = source.into_iter().chain([type_name(c.content_type).to_string(), self.clip_size(c)]).collect::<Vec<_>>().join(" · ");
            div()
                .h(px(CAPSULE))
                .pl(px(30.0))
                .pb(px(10.0))
                .flex()
                .items_center()
                .when_some(mark.clone(), |d, m| d.child(app_tile(&m, 14.0)).child(div().w(px(6.0))))
                .child(sans(12.0, W4, alpha(ink, 0.7)).truncate().child(text))
        });
        let row = div()
            .px(px(8.0))
            .rounded(px(6.0))
            .flex()
            .flex_col()
            .when(selected, |d| d.bg(t.stage))
            .child(line)
            .children(capsule)
            // Over the row, so it doesn't push the line in.
            .when(order.is_some() && !selected, |d| {
                d.relative().child(div().absolute().inset_0().rounded(px(6.0)).border(px(1.5)).border_color(t.ring))
            });
        self.clip_hit(c.id, row, cx).into_any_element()
    }

    /// A scrolling list of rows, kept in view on the selected one. Rows are built near the view and
    /// around the selected row, which the list may be about to scroll to; it is always built, because
    /// its capsule makes it taller.
    fn row_list(
        &mut self,
        key: &str,
        clips: &[ClipDto],
        o: &RowOpts,
        hairline_after: Option<usize>,
        window: &Window,
        cx: &mut Context<Self>,
    ) -> Stateful<Div> {
        let t = theme(cx).clone();
        let scroll = self.list_scrolls.entry(key.to_string()).or_insert_with(ScrollHandle::new).clone();
        // No list is taller than the window.
        let viewport = f32::from(window.viewport_size().height);
        let extent = clips.len() as f32 * o.height;
        // After a search the offset can still be past the new end, until the list is laid out.
        let offset = (-f32::from(scroll.offset().y)).clamp(0.0, extent);
        let view = offset.min((extent - viewport).max(0.0));
        let span = offset - view + viewport;
        let at = self.selected.and_then(|id| clips.iter().position(|c| c.id == id));
        let mut rows: Vec<AnyElement> = Vec::with_capacity(clips.len() + 1);
        for (i, c) in clips.iter().enumerate() {
            let top = i as f32 * o.height;
            let by_selected = at.is_some_and(|s| near(top, o.height, (s as f32 * o.height - viewport).max(0.0), 2.0 * viewport));
            if by_selected || near(top, o.height, view, span) {
                rows.push(self.list_row(c, o, cx));
            } else {
                rows.push(div().h(px(o.height)).flex_none().into_any_element());
            }
            if Some(i) == hairline_after {
                rows.push(div().h(px(1.0)).mx(px(8.0)).my(px(6.0)).flex_none().bg(t.ink(t.hl)).into_any_element());
            }
        }
        div()
            .id(ElementId::Name(format!("rows-{key}").into()))
            .flex()
            .flex_col()
            .overflow_y_scroll()
            .track_scroll(&scroll)
            .children(rows)
    }

    /// Scrolls the list that holds the newly selected clip to it.
    fn reveal_row(&mut self, key: &str, clips: &[ClipDto], hairline_after: Option<usize>, id: i64) {
        if let Some(i) = clips.iter().position(|c| c.id == id) {
            let child = if hairline_after.is_some_and(|h| i > h) { i + 1 } else { i };
            if let Some(s) = self.list_scrolls.get(key) {
                s.scroll_to_item(child);
            }
        }
    }

    // ── Sectioned ──

    /// Pinned, Today, Earlier and From phone side by side, or one Results column while searching;
    /// each column scrolls on its own.
    pub(super) fn render_sectioned(&mut self, window: &mut Window, cx: &mut Context<Self>) -> AnyElement {
        let t = theme(cx).clone();
        let density = Density::parse(&self.settings.density);
        let panel_width = f32::from(window.viewport_size().width);
        let clips = self.clips.clone();
        let sections: Vec<(&str, Vec<ClipDto>)> = if !self.query.is_empty() || self.type_token.is_some() || self.date_token.is_some() {
            vec![("Results", clips)]
        } else {
            let today = chrono::Local::now().date_naive();
            let is_today = |c: &ClipDto| {
                chrono::DateTime::from_timestamp_millis(c.created_at).is_some_and(|d| d.with_timezone(&chrono::Local).date_naive() == today)
            };
            let pick = |f: &dyn Fn(&ClipDto) -> bool| clips.iter().filter(|c| f(c)).cloned().collect::<Vec<_>>();
            [
                ("Pinned", pick(&|c| c.is_pinned)),
                ("Today", pick(&|c| !c.is_pinned && c.source_device_name.is_none() && is_today(c))),
                ("Earlier", pick(&|c| !c.is_pinned && c.source_device_name.is_none() && !is_today(c))),
                ("From phone", pick(&|c| !c.is_pinned && c.source_device_name.is_some())),
            ]
            .into_iter()
            .filter(|(_, c)| !c.is_empty())
            .collect()
        };
        let o = RowOpts { capsule: false, budget: Some(sectioned_budget(panel_width)), middle_text: false, show_source: true, height: list_row_height(density) };
        if self.revealed_for != self.selected {
            self.revealed_for = self.selected;
            if let Some(id) = self.selected {
                for (title, list) in &sections {
                    self.reveal_row(title, list, None, id);
                }
            }
        }
        let mut columns: Vec<AnyElement> = Vec::new();
        for k in 0..4 {
            let col = match sections.get(k) {
                Some((title, list)) => div()
                    .flex_1()
                    .min_w_0()
                    .flex()
                    .flex_col()
                    .child(
                        div()
                            .h(px(24.0))
                            .px(px(8.0))
                            .flex()
                            .items_baseline()
                            .gap(px(8.0))
                            .child(sans(12.0, W5, t.ink(t.t2)).child(title.to_string()))
                            .child(sans(12.0, W4, t.ink(t.t3)).child(list.len().to_string())),
                    )
                    .child(self.row_list(title, list, &o, None, window, cx).flex_1().min_h_0())
                    .into_any_element(),
                None => div().flex_1().into_any_element(),
            };
            columns.push(col);
        }
        div().size_full().px(px(16.0)).py(px(10.0)).flex().gap(px(24.0)).children(columns).into_any_element()
    }

    // ── Spotlight ──

    /// The list, the selected clip large on the inverted surface, and its information with Paste
    /// and the type's secondary.
    pub(super) fn render_spotlight(&mut self, window: &mut Window, cx: &mut Context<Self>) -> AnyElement {
        let t = theme(cx).clone();
        let density = Density::parse(&self.settings.density);
        let clips = self.clips.clone();
        let o = RowOpts { capsule: false, budget: None, middle_text: false, show_source: true, height: list_row_height(density) };
        if let Some(i) = self.take_reveal()
            && let Some(s) = self.list_scrolls.get("spotlight")
        {
            s.scroll_to_item(i);
        }
        let list = div()
            .w(px(SPOTLIGHT_LIST))
            .flex_none()
            .p(px(8.0))
            .border_r_1()
            .border_color(t.ink(t.hl))
            .flex()
            .flex_col()
            .child(self.row_list("spotlight", &clips, &o, None, window, cx).flex_1().min_h_0());
        let selected = if self.multi() { None } else { self.selected_clip().cloned() };
        let detail = div().flex_1().min_w_0().py(px(10.0)).px(px(12.0)).children(selected.clone().map(|c| {
            let masked = self.is_masked(&c);
            let inner: AnyElement = if masked { masked_secret(&t, Some(t.stagefg)).into_any_element() } else { self.spotlight_detail(&c, &t) };
            let id = c.id;
            div()
                .size_full()
                .py(px(20.0))
                .px(px(24.0))
                .rounded(px(8.0))
                .overflow_hidden()
                .bg(t.stage)
                .on_mouse_down(
                    gpui_kit::MouseButton::Right,
                    cx.listener(move |p, ev: &gpui_kit::MouseDownEvent, _, cx| {
                        cx.stop_propagation();
                        p.open_context(id, (f32::from(ev.position.x), f32::from(ev.position.y)), cx);
                    }),
                )
                .child(div().max_w(px(880.0)).size_full().child(inner))
        }));
        let info = div()
            .w(px(SPOTLIGHT_INFO))
            .flex_none()
            .pt(px(20.0))
            .px(px(20.0))
            .pb(px(16.0))
            .border_l_1()
            .border_color(t.ink(t.hl))
            .flex()
            .flex_col()
            .children(selected.map(|c| self.spotlight_info(&c, cx)));
        div().size_full().flex().child(list).child(detail).child(info).into_any_element()
    }

    fn spotlight_detail(&mut self, c: &ClipDto, t: &Theme) -> AnyElement {
        let ink = t.stagefg;
        let soft = alpha(ink, 0.68);
        let q = self.query.clone();
        match c.content_type {
            ContentType::Link => {
                let domain = split_url(&c.preview).map_or(c.preview.clone(), |(d, _)| d);
                let letter = initial(&domain);
                let title = c.preview_title.clone();
                div()
                    .flex()
                    .flex_col()
                    .child(
                        div()
                            .flex()
                            .items_center()
                            .gap(px(12.0))
                            .child(
                                div()
                                    .size(px(24.0))
                                    .flex_none()
                                    .flex()
                                    .items_center()
                                    .justify_center()
                                    .rounded(px(4.0))
                                    .bg(rgb(0x232323))
                                    .child(sans(14.0, W6, rgb(0xFFFFFF)).child(letter)),
                            )
                            .child(match &title {
                                Some(_) => sans(14.0, W4, alpha(ink, 0.72)).truncate().child(domain.clone()).into_any_element(),
                                None => div()
                                    .font_family(SANS)
                                    .text_size(px(28.0))
                                    .line_height(px(34.0))
                                    .font_weight(W6)
                                    .text_color(ink)
                                    .truncate()
                                    .child(highlighted(&domain, &q, ink))
                                    .into_any_element(),
                            }),
                    )
                    .child(div().h(px(12.0)))
                    .when_some(title, |d, title| {
                        d.child(div().font_family(SANS).text_size(px(28.0)).line_height(px(34.0)).font_weight(W6).text_color(ink).line_clamp(2).text_ellipsis().child(highlighted(&title, &q, ink)))
                            .child(div().h(px(12.0)))
                    })
                    .child(div().font_family(MONO).text_size(px(13.0)).line_height(px(20.0)).text_color(soft).line_clamp(8).text_ellipsis().child(highlighted(&c.preview, &q, ink)))
                    .into_any_element()
            }
            ContentType::Text => div()
                .font_family(SANS)
                .text_size(px(20.0))
                .line_height(px(30.0))
                .text_color(ink)
                .line_clamp(9).text_ellipsis()
                .child(highlighted(&c.preview, &q, ink))
                .into_any_element(),
            ContentType::Code => div()
                .flex()
                .flex_col()
                .children(split_lines(&c.preview).into_iter().take(11).map(|l| code_line(l, 15.0, 24.0, ink, soft)))
                .into_any_element(),
            ContentType::Image => {
                let size = self.db.lock().unwrap().image_size(c.id);
                let thumb = self.thumbnail(c);
                div()
                    .size_full()
                    .flex()
                    .flex_col()
                    .child(div().flex_1().min_h_0().when_some(thumb, |d, th| d.child(crate::ui::fitted(th.image))))
                    .child(div().h(px(8.0)))
                    .child(sans(13.0, W4, soft).truncate().child(size.map_or(c.preview.clone(), |(w, h)| format!("{w} × {h}"))))
                    .into_any_element()
            }
            ContentType::Color => div()
                .flex()
                .items_center()
                .gap(px(24.0))
                .child(div().size(px(120.0)).flex_none().rounded(px(8.0)).when_some(parse_css_color(&c.preview), |d, col| d.bg(col)))
                .child(mono(28.0, W6, ink).truncate().child(c.preview.trim().to_string()))
                .into_any_element(),
            ContentType::Emoji => div().text_size(px(72.0)).line_height(px(72.0)).child(c.preview.trim().to_string()).into_any_element(),
            ContentType::File => div()
                .flex()
                .flex_col()
                .child(glyph("file", 28.0, soft))
                .child(div().h(px(12.0)))
                .child(sans(20.0, W6, ink).line_height(px(28.0)).line_clamp(2).text_ellipsis().child(c.preview.clone()))
                .child(div().h(px(4.0)))
                .child(sans(13.0, W4, soft).child(file_label(c.byte_size, &c.mime, &c.preview)))
                .into_any_element(),
        }
    }

    /// The type's secondary action, as the stage's button runs it.
    pub(super) fn run_secondary(&mut self, c: &ClipDto, cx: &mut Context<Self>) {
        let id = c.id;
        if self.is_secret(c) {
            return self.toggle_reveal(id, cx);
        }
        match c.content_type {
            ContentType::Link | ContentType::Image | ContentType::File => self.open(id, cx),
            ContentType::Text | ContentType::Code => self.start_edit(id, cx),
            ContentType::Color => self.open_colour(id, cx),
            ContentType::Emoji => self.copy_only(id, cx),
        }
    }

    fn spotlight_info(&mut self, c: &ClipDto, cx: &mut Context<Self>) -> AnyElement {
        let t = theme(cx).clone();
        let source = c.source_device_name.clone().or_else(|| app_mark(c.source_app.as_deref()).map(|m| m.name));
        let mut rows: Vec<(&str, String, bool)> = Vec::new();
        if let Some(s) = source {
            rows.push(("Source", s, false));
        }
        rows.push(("Type", format!("{} · {}", type_name(c.content_type), self.clip_size(c)), false));
        rows.push(("Copied", relative_time(c.created_at, self.now), false));
        if let Some((text, warn)) = self.phone_row(c) {
            rows.push(("Phone", text, warn));
        }
        let secret = self.is_secret(c);
        let (label, keys) = if secret {
            (if self.revealed.contains(&c.id) { "Hide" } else { "Reveal" }, "Ctrl U")
        } else {
            secondary_for(c.content_type)
        };
        let id = c.id;
        let clip = c.clone();
        div()
            .size_full()
            .flex()
            .flex_col()
            .gap(px(6.0))
            .children(rows.into_iter().map(|(k, v, warn)| {
                div()
                    .h(px(20.0))
                    .flex()
                    .items_baseline()
                    .child(sans(12.0, W4, t.ink(t.t3)).w(px(96.0)).flex_none().child(k))
                    .child(sans(13.0, W4, if warn { t.warnt } else { t.ink(t.t2) }).flex_1().min_w_0().truncate().child(v))
            }))
            .child(div().flex_1())
            .child(
                div()
                    .flex()
                    .items_center()
                    .gap(px(8.0))
                    .child(primary_btn("spotlight-paste", "Paste", "↵", 28.0, None, cx.listener(move |p, _: &ClickEvent, _, cx| p.paste(id, cx)), cx))
                    .child(text_btn("spotlight-secondary", label, keys, 28.0, Some(Box::new(cx.listener(move |p, _: &ClickEvent, _, cx| p.run_secondary(&clip, cx)))), cx)),
            )
            .into_any_element()
    }

    // ── The column, docked left or right ──

    /// One row per clip; the selected row inverts and opens its capsule.
    pub(super) fn render_vertical(&mut self, window: &mut Window, cx: &mut Context<Self>) -> AnyElement {
        let density = Density::parse(&self.settings.density);
        let clips = self.clips.clone();
        let last_pinned = clips.iter().take_while(|c| c.is_pinned).count().checked_sub(1);
        let hairline = last_pinned.filter(|&l| l < clips.len() - 1);
        let o = RowOpts { capsule: true, budget: Some(VERTICAL_BUDGET), middle_text: true, show_source: false, height: (36.0 * density.scale()).round() };
        if self.revealed_for != self.selected {
            self.revealed_for = self.selected;
            if let Some(id) = self.selected {
                self.reveal_row("vertical", &clips, hairline, id);
            }
        }
        let list = self.row_list("vertical", &clips, &o, hairline, window, cx).flex_1().min_h_0();
        let bar = self.list_scrolls.get("vertical").map(|s| crate::ui::scroll_thumb(s, 12.0, theme(cx).ink(0.2)));
        div().relative().size_full().px(px(8.0)).py(px(6.0)).flex().flex_col().child(list).children(bar).into_any_element()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn middle_truncation_keeps_both_ends() {
        assert_eq!(middle_truncate("github.com/parth/clippy/pull/42", 15), "github.…pull/42");
        assert_eq!(middle_truncate("short", 15), "short");
        assert_eq!(middle_truncate("abcdef", 2), "abcdef");
    }

    #[test]
    fn sectioned_budget_from_width() {
        assert_eq!(sectioned_budget(2560.0), 62);
        assert_eq!(sectioned_budget(400.0), 3);
    }
}
