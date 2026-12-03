//! A clip as a v2 card (design extract §3.2.1): an app-tinted band over a per-type body, the hover
//! bar, the multi-select order badge. Port of 0.5's `panel/cards/clip_card.dart`, `card_body.dart`,
//! `hover_bar.dart` and `highlight.dart`.

use std::cell::RefCell;
use std::ops::Range;
use std::sync::Arc;

use clippy_core::model::{ClipDto, ContentType};
use gpui_kit::prelude::*;
use gpui_kit::{AnyElement, Div, HighlightStyle, SharedString, Image, ObjectFit, Rgba, StyledText, div, img, px, rgba};
use regex::{Regex, RegexBuilder};
use unicode_segmentation::UnicodeSegmentation;

use crate::meta::{AppMark, app_mark, code_language, file_label, ink_on, parse_css_color, relative_time, split_url};
use crate::oklch::mix_oklch;
use crate::theme::{Theme, alpha};
use crate::ui::{MONO, SANS, W4, W5, W6, glyph, glyph_filled, mono, sans};

/// Card height in Cards; 232 under the incognito banner.
pub const CARD_HEIGHT: f32 = 272.0;
pub const BAND_HEIGHT: f32 = 48.0;

/// A decoded thumbnail or favicon.
#[derive(Clone)]
pub struct LoadedImage {
    pub image: Arc<Image>,
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Density {
    Compact,
    Comfortable,
    Spacious,
}

impl Density {
    pub fn parse(s: &str) -> Density {
        match s {
            "compact" => Density::Compact,
            "spacious" => Density::Spacious,
            _ => Density::Comfortable,
        }
    }
    /// Card widths ×0.88 / ×1 / ×1.12.
    pub fn scale(self) -> f32 {
        match self {
            Density::Compact => 0.88,
            Density::Comfortable => 1.0,
            Density::Spacious => 1.12,
        }
    }
}

// ── Search highlight (highlight.dart) ──

thread_local! {
    /// The query's words as patterns, compiled once for every label on the panel.
    static TERMS: RefCell<(String, Vec<Regex>)> = const { RefCell::new((String::new(), Vec::new())) };
}

/// Byte ranges of each query word where it starts a word in `text`, case-insensitively, as the
/// FTS prefix search finds them. They snap to whole letters (grapheme clusters), so a mark never
/// splits an emoji or a combined character; overlapping ranges merge.
pub fn match_ranges(text: &str, query: &str) -> Vec<Range<usize>> {
    if text.is_empty() || query.trim().is_empty() {
        return Vec::new();
    }
    let mut ranges: Vec<Range<usize>> = Vec::new();
    TERMS.with_borrow_mut(|(made_for, terms)| {
        if made_for != query {
            *made_for = query.to_string();
            let pattern = |t: &str| RegexBuilder::new(&regex::escape(t)).case_insensitive(true).build().ok();
            *terms = query.split_whitespace().filter_map(pattern).collect();
        }
        for re in terms.iter() {
            let mut from = 0;
            while let Some(m) = re.find_at(text, from) {
                if text[..m.start()].chars().next_back().is_none_or(|c| !c.is_alphanumeric()) {
                    ranges.push(m.range());
                    from = m.end();
                } else {
                    from = m.start() + text[m.start()..].chars().next().map_or(1, char::len_utf8);
                }
            }
        }
    });
    if ranges.is_empty() {
        return ranges;
    }
    let bounds: Vec<usize> = text.grapheme_indices(true).map(|(i, _)| i).chain([text.len()]).collect();
    for r in &mut ranges {
        r.start = bounds[bounds.partition_point(|&b| b <= r.start) - 1];
        r.end = bounds[bounds.partition_point(|&b| b < r.end)];
    }
    ranges.sort_by_key(|r| r.start);
    let mut merged: Vec<Range<usize>> = Vec::new();
    for r in ranges {
        match merged.last_mut() {
            Some(last) if r.start <= last.end => last.end = last.end.max(r.end),
            _ => merged.push(r),
        }
    }
    merged
}

/// `s`'s first letter in capitals (a whole grapheme cluster), or "?" when there's none.
pub fn initial(s: &str) -> String {
    s.graphemes(true).next().map_or("?".into(), str::to_uppercase)
}

/// `text` with the query's matches marked (background ink 22%, full ink).
pub fn highlighted(text: &str, query: &str, ink: Rgba) -> StyledText {
    let style = HighlightStyle { background_color: Some(alpha(ink, 0.22).into()), color: Some(ink.into()), ..Default::default() };
    let ranges = match_ranges(text, query).into_iter().map(|r| (r, style)).collect::<Vec<_>>();
    StyledText::new(text.to_string()).with_highlights(ranges)
}

/// Source lines, whatever the line ends.
pub fn split_lines(text: &str) -> Vec<&str> {
    text.split(['\n', '\u{2028}', '\u{2029}']).map(|l| l.strip_suffix('\r').unwrap_or(l)).collect()
}

/// One source line: the head word at 500 in `head`, the rest in `rest`, never wrapped.
pub fn code_line(line: &str, size: f32, line_height: f32, head: Rgba, rest: Rgba) -> Div {
    let lead = line.len() - line.trim_start().len();
    let word_end = line[lead..].find(char::is_whitespace).map_or(line.len(), |i| lead + i);
    let (h, r) = line.split_at(word_end);
    let head_style = HighlightStyle { color: Some(head.into()), font_weight: Some(W5), ..Default::default() };
    let styled = StyledText::new(line.to_string()).with_highlights(vec![(0..h.len(), head_style)]);
    let _ = r;
    div()
        .font_family(MONO)
        .text_size(px(size))
        .line_height(px(line_height))
        .text_color(rest)
        .whitespace_nowrap()
        .overflow_hidden()
        .text_ellipsis()
        .child(styled)
}

// ── Pieces ──

/// An app's letter tile in its colour.
pub fn app_tile(mark: &AppMark, size: f32) -> Div {
    let radius = if size >= 21.0 { 6.0 } else { 3.0 };
    div()
        .size(px(size))
        .flex()
        .flex_none()
        .items_center()
        .justify_center()
        .rounded(px(radius))
        .bg(mark.color)
        .border_1()
        .border_color(rgba(0xFFFFFF2E))
        .child(sans((size * 0.6).round(), W6, gpui_kit::white()).line_height(px(size)).child(mark.initial.clone()))
}

/// A masked secret: ten dots, then why and what it means.
pub fn masked_secret(t: &Theme, ink: Option<Rgba>) -> Div {
    let soft: Rgba = ink.map_or(t.ink(t.t3), |i| alpha(i, 0.62));
    div()
        .flex()
        .flex_col()
        .child(mono(18.0, W4, ink.unwrap_or(t.ink(t.t2))).flex().gap(px(1.33)).children((0..10).map(|_| "•")))
        .child(div().h(px(10.0)))
        .child(sans(12.0, W4, soft).line_height(px(18.0)).child("Hidden · Ctrl U to reveal"))
        .child(sans(12.0, W4, soft).line_height(px(18.0)).child("Never syncs to your phone"))
}

/// The band (X§3.2.1): the source in the app's colour, the time and the code language, the
/// favourite star, the Ctrl hint and the app tile.
pub fn band(clip: &ClipDto, hint: Option<usize>, now: i64, height: f32, size: Option<(u32, u32)>, t: &Theme) -> Div {
    let phone = clip.source_device_name.clone();
    let mark = if phone.is_none() { app_mark(clip.source_app.as_deref()) } else { None };
    let time = relative_time(clip.created_at, now);
    let name = phone.clone().or_else(|| mark.as_ref().map(|m| m.name.clone())).unwrap_or_else(|| time.clone());
    let mut sub: Vec<String> = Vec::new();
    if phone.is_some() || mark.is_some() {
        sub.push(time);
    }
    if clip.content_type == ContentType::Code
        && let Some(lang) = code_language(&clip.preview)
    {
        sub.push(lang.into());
    }
    if let Some((w, h)) = size {
        sub.push(format!("{w} × {h}"));
    }
    let sub = sub.join(" · ");
    let tint = match &mark {
        Some(m) => mix_oklch(m.color, t.card, t.bm),
        None => t.ink_over(0.07, t.card),
    };
    div()
        .h(px(height))
        .flex_none()
        .flex()
        .items_center()
        .rounded_t(RADIUS)
        .pl(px(12.0))
        .pr(px(10.0))
        .bg(tint)
        .child(
            div()
                .flex_1()
                .min_w_0()
                .flex()
                .flex_col()
                .justify_center()
                .gap(px(1.0))
                .child(sans(14.0, W6, t.fg).truncate().child(name))
                .when(!sub.is_empty(), |d| d.child(sans(12.0, W4, alpha(t.fg, 0.8)).truncate().child(sub))),
        )
        .when(clip.is_favorite, |d| d.child(div().w(px(8.0))).child(glyph_filled("star", 12.0, t.fg)))
        .when_some(hint, |d, h| d.child(div().w(px(8.0))).child(sans(12.0, W4, alpha(t.fg, 0.7)).child(h.to_string())))
        .when_some(mark, |d, m| d.child(div().w(px(8.0))).child(app_tile(&m, if height < 48.0 { 20.0 } else { 24.0 })))
        .when(phone.is_some(), |d| d.child(div().w(px(8.0))).child(glyph("phone", 14.0, alpha(t.fg, 0.8))))
}

/// A card's corners. GPUI clips to rectangles, so what reaches them is rounded too.
const RADIUS: gpui_kit::Pixels = px(8.0);

/// What the body needs beyond the clip.
pub struct BodyInput<'a> {
    pub clip: &'a ClipDto,
    pub query: &'a str,
    pub width: f32,
    pub height: f32,
    pub emoji_size: f32,
    pub masked: bool,
    pub thumbnail: Option<LoadedImage>,
    pub favicon: Option<LoadedImage>,
}

fn padded(child: impl IntoElement) -> Div {
    div().size_full().px(px(14.0)).py(px(12.0)).overflow_hidden().child(child)
}

/// A card's body under its band, per clip type (design extract §4).
pub fn body(b: &BodyInput, t: &Theme) -> AnyElement {
    let clip = b.clip;
    if b.masked {
        return padded(masked_secret(t, None)).into_any_element();
    }
    match clip.content_type {
        ContentType::Image => {
            let bg = t.ink(0.04);
            let frame = div().size_full().rounded_b(RADIUS).bg(bg).overflow_hidden();
            let r = crate::ui::fitted_radius(clip.thumb_width.zip(clip.thumb_height), b.width, b.height, 8.0);
            match b.thumbnail.clone() {
                Some(l) => frame.child(crate::ui::fitted(l.image).rounded_b(px(r))).into_any_element(),
                None => frame.into_any_element(),
            }
        }
        ContentType::Color => {
            let colour = parse_css_color(&clip.preview);
            div()
                .size_full()
                .rounded_b(RADIUS)
                .when_some(colour, |d, c| d.bg(c))
                .px(px(14.0))
                .py(px(12.0))
                .flex()
                .flex_col()
                .justify_end()
                .child(mono(15.0, W5, colour.map_or(t.fg, ink_on)).truncate().child(clip.preview.trim().to_string()))
                .into_any_element()
        }
        ContentType::Emoji => div()
            .size_full()
            .flex()
            .items_center()
            .justify_center()
            .text_size(px(b.emoji_size))
            .line_height(px(b.emoji_size))
            .child(clip.preview.trim().to_string())
            .into_any_element(),
        ContentType::Code => {
            let n = ((b.height - 24.0) / 21.0).floor().max(1.0) as usize;
            padded(
                div()
                    .flex()
                    .flex_col()
                    .children(split_lines(&clip.preview).into_iter().take(n).map(|l| code_line(l, 13.0, 21.0, t.fg, t.ink(t.t2)))),
            )
            .into_any_element()
        }
        ContentType::Link => padded(link_body(b, t)).into_any_element(),
        ContentType::File => {
            let roomy = b.height >= 160.0;
            let lines = (((b.height - 24.0 - if roomy { 38.0 } else { 0.0 } - 20.0) / 21.0).floor() as usize).clamp(1, 3);
            padded(
                div()
                    .flex()
                    .flex_col()
                    .when(roomy, |d| d.child(glyph("file", 28.0, t.ink(t.t2))).child(div().h(px(10.0))))
                    .child(sans(15.0, W5, t.fg).line_height(px(21.0)).line_clamp(lines).text_ellipsis().child(clip.preview.clone()))
                    .child(div().h(px(4.0)))
                    .child(sans(12.0, W4, t.ink(t.t3)).child(file_label(clip.byte_size, &clip.mime, &clip.preview))),
            )
            .into_any_element()
        }
        ContentType::Text => {
            let lines = ((b.height - 24.0) / 22.0).floor().max(1.0) as usize;
            padded(
                div()
                    .font_family(SANS)
                    .text_size(px(15.0))
                    .line_height(px(22.0))
                    .text_color(t.fg)
                    .line_clamp(lines).text_ellipsis()
                    .child(highlighted(&clip.preview, b.query, t.fg)),
            )
            .into_any_element()
        }
    }
}

fn link_body(b: &BodyInput, t: &Theme) -> Div {
    let clip = b.clip;
    let (domain, path) = split_url(&clip.preview).unwrap_or_else(|| (clip.preview.clone(), String::new()));
    let letter = initial(&domain);
    let tile = |size: f32| {
        div()
            .size(px(size))
            .flex()
            .flex_none()
            .items_center()
            .justify_center()
            .rounded(px(5.0))
            .bg(t.ink(0.12))
            .child(sans(14.0, W6, t.ink(0.9)).child(letter.clone()))
    };
    if let Some(title) = &clip.preview_title {
        // Previews on: the favicon tile, the domain at 12, then the title at 16/22/500.
        let fav: AnyElement = match b.favicon.clone() {
            Some(f) => img(f.image).size(px(24.0)).rounded(px(5.0)).object_fit(ObjectFit::Contain).flex_none().into_any_element(),
            None => tile(24.0).into_any_element(),
        };
        let lines = (((b.height - 56.0) / 22.0).floor() as usize).clamp(1, 12);
        return div()
            .flex()
            .flex_col()
            .child(div().flex().items_center().child(fav).child(div().w(px(10.0))).child(sans(12.0, W4, t.ink(t.t3)).truncate().child(domain)))
            .child(div().h(px(8.0)))
            .child(
                div()
                    .font_family(SANS)
                    .text_size(px(16.0))
                    .line_height(px(22.0))
                    .font_weight(W5)
                    .text_color(t.fg)
                    .line_clamp(lines).text_ellipsis()
                    .child(highlighted(title, b.query, t.fg)),
            );
    }
    let lines = (((b.height - 56.0) / 20.0).floor() as usize).max(1);
    div()
        .flex()
        .flex_col()
        .child(
            div()
                .flex()
                .items_center()
                .child(tile(24.0))
                .child(div().w(px(10.0)))
                .child(div().flex_1().min_w_0().font_family(SANS).text_size(px(15.0)).font_weight(W5).text_color(t.fg).truncate().child(highlighted(&domain, b.query, t.fg))),
        )
        .when(!path.is_empty(), |d| {
            d.child(div().h(px(8.0))).child(
                div()
                    .font_family(MONO)
                    .text_size(px(13.0))
                    .line_height(px(20.0))
                    .text_color(t.ink(t.t2))
                    .line_clamp(lines).text_ellipsis()
                    .child(highlighted(&path, b.query, t.fg)),
            )
        })
}

/// The 2 px ring at offset 2 around a chosen (or, in Mosaic, selected) card.
pub fn chosen_ring(color: Rgba, radius: f32) -> Div {
    div().absolute().top(px(-4.0)).left(px(-4.0)).right(px(-4.0)).bottom(px(-4.0)).rounded(px(radius + 4.0)).border_2().border_color(color)
}

/// The multi-select order badge: the paste order.
pub fn order_badge(order: usize, t: &Theme) -> Div {
    div()
        .absolute()
        .right(px(10.0))
        .bottom(px(10.0))
        .size(px(24.0))
        .flex()
        .items_center()
        .justify_center()
        .rounded(px(4.0))
        .bg(t.ring)
        .child(sans(13.0, W6, t.bg).child(order.to_string()))
}

/// The hover bar's shell (X§3.2.1): pop surface with a hairline ring; the panel fills the buttons.
pub fn hover_bar_shell(t: &Theme) -> Div {
    div()
        .flex()
        .items_center()
        .p(px(2.0))
        .rounded(px(4.0))
        .bg(t.pop)
        .shadow(vec![crate::ui::shadow(t.ink(t.hl), 0.0, 0.0, 0.0, 1.0)])
}

/// The card's own shell: the 8 px surface, band and body, and over them its 1 px ring (32% while
/// the card, whose group is `group`, has the pointer).
pub fn card_shell(group: SharedString, band_el: Div, body_el: AnyElement, t: &Theme) -> Div {
    let hover_ring = t.ink(0.32);
    div()
        .relative()
        .size_full()
        .rounded(RADIUS)
        .overflow_hidden()
        .bg(t.card)
        .flex()
        .flex_col()
        .child(band_el)
        .child(div().flex_1().min_h_0().overflow_hidden().child(body_el))
        .child(
            div()
                .absolute()
                .inset_0()
                .rounded(RADIUS)
                .border_1()
                .border_color(t.ink(0.06))
                .group_hover(group, move |s| s.border_color(hover_ring)),
        )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn matches_start_words_only() {
        assert_eq!(match_ranges("Standup moved to 10:30", "mov"), vec![8..11]);
        assert_eq!(match_ranges("remove", "mov"), Vec::<Range<usize>>::new());
        assert_eq!(match_ranges("Foo foo", "FOO"), vec![0..3, 4..7]);
        assert_eq!(match_ranges("abc", ""), Vec::<Range<usize>>::new());
        // A letter whose lower case is longer, and letters that are more than one character.
        assert_eq!(match_ranges("İzmir trip", "trip"), vec![7..11]);
        assert_eq!(match_ranges("e\u{301}te\u{301} x", "e"), vec![0..3]);
        assert_eq!(match_ranges("👩\u{200d}💻 ok", "👩"), vec![0..11]);
    }

    #[test]
    fn lines_split_any_line_end() {
        assert_eq!(split_lines("a\r\nb\nc\u{2028}d"), vec!["a", "b", "c", "d"]);
    }
}
