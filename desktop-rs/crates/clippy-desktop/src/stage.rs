//! The selected clip, expanded in place (design extract §3.2.2): an inverted surface with the clip
//! large and its actions inline. Port of 0.5's `panel/cards/stage.dart`. The panel supplies the
//! action row (it carries the click handlers).

use clippy_core::model::{ClipDto, ContentType};
use gpui_kit::prelude::*;
use gpui_kit::{AnyElement, Div, div, px, rgba};

use crate::card::{LoadedImage, app_tile, code_line, highlighted, masked_secret, split_lines};
use crate::meta::{app_mark, file_label, parse_css_color, relative_time, split_url};
use crate::theme::{Theme, alpha};
use crate::ui::{MONO, SANS, W4, W6, glyph, glyph_filled, mono, sans};

/// The type's secondary action on the stage and in the footer: (label, keys).
pub fn secondary_for(t: ContentType) -> (&'static str, &'static str) {
    match t {
        ContentType::Link => ("Open link", "Ctrl O"),
        ContentType::Text | ContentType::Code => ("Edit", "Ctrl E"),
        ContentType::Image | ContentType::File => ("Open", "Ctrl O"),
        // Colour detail holds Copy HEX and the 1–4 keys; the stage offers the detail itself.
        ContentType::Color => ("Details", "Space"),
        ContentType::Emoji => ("Copy only", "Ctrl ↵"),
    }
}

/// The stage's width: 620 on a panel 1920 or wider, else 520.
pub fn stage_width(panel_width: f32) -> f32 {
    if panel_width >= 1920.0 { 620.0 } else { 520.0 }
}

pub struct StageInput<'a> {
    pub clip: &'a ClipDto,
    pub query: &'a str,
    pub height: f32,
    pub now: i64,
    pub masked: bool,
    pub thumbnail: Option<LoadedImage>,
    /// The image's full size (W × H on the stage).
    pub image_size: Option<(u32, u32)>,
}

fn media(s: &StageInput) -> Option<AnyElement> {
    let clip = s.clip;
    match clip.content_type {
        ContentType::Image => {
            let (w, h) = s
                .image_size
                .or(clip.thumb_width.zip(clip.thumb_height))
                .map(|(w, h)| (w as f32, h.max(1) as f32))
                .unwrap_or((1.0, 1.0));
            let width = (w / h * s.height).clamp(48.0, 340.0).round();
            let r = crate::ui::fitted_radius(Some((w as u32, h as u32)), width, s.height, 8.0);
            Some(
                div()
                    .w(px(width))
                    .h_full()
                    .flex_none()
                    .rounded_l(px(8.0))
                    .bg(rgba(0x0000001A))
                    .when_some(s.thumbnail.clone(), |d, l| d.child(crate::ui::fitted(l.image).rounded_l(px(r))))
                    .into_any_element(),
            )
        }
        ContentType::Color => Some(
            div().w(px(200.0)).h_full().flex_none().rounded_l(px(8.0)).when_some(parse_css_color(&clip.preview), |d, c| d.bg(c)).into_any_element(),
        ),
        ContentType::Emoji => Some(
            div()
                .w(px(200.0))
                .h_full()
                .flex_none()
                .rounded_l(px(8.0))
                .bg(rgba(0x0000000F))
                .flex()
                .items_center()
                .justify_center()
                .text_size(px(72.0))
                .line_height(px(72.0))
                .child(clip.preview.trim().to_string())
                .into_any_element(),
        ),
        _ => None,
    }
}

fn meta(s: &StageInput, t: &Theme) -> Div {
    let clip = s.clip;
    let ink = t.stagefg;
    let phone = clip.source_device_name.clone();
    let mark = if phone.is_none() { app_mark(clip.source_app.as_deref()) } else { None };
    let mut parts: Vec<String> = Vec::new();
    if let Some(n) = phone.clone().or_else(|| mark.as_ref().map(|m| m.name.clone())) {
        parts.push(n);
    }
    parts.push(relative_time(clip.created_at, s.now));
    if clip.content_type == ContentType::Link
        && let Some((domain, _)) = split_url(&clip.preview)
    {
        parts.push(domain);
    }
    div()
        .h(px(20.0))
        .flex_none()
        .flex()
        .items_center()
        .when_some(mark, |d, m| d.child(app_tile(&m, 20.0)).child(div().w(px(8.0))))
        .when(phone.is_some(), |d| d.child(glyph("phone", 14.0, ink)).child(div().w(px(8.0))))
        .child(sans(13.0, W4, alpha(ink, 0.72)).flex_1().min_w_0().truncate().child(parts.join(" · ")))
        .when(clip.is_favorite, |d| d.child(glyph_filled("star", 14.0, ink)))
}

fn content(s: &StageInput, t: &Theme) -> AnyElement {
    let ink = t.stagefg;
    let soft = alpha(ink, 0.68);
    let clip = s.clip;
    if s.masked {
        return masked_secret(t, Some(ink)).into_any_element();
    }
    match clip.content_type {
        ContentType::Link => {
            let (domain, path) = split_url(&clip.preview).unwrap_or_else(|| (clip.preview.clone(), String::new()));
            div()
                .flex()
                .flex_col()
                .child(
                    div()
                        .font_family(SANS)
                        .text_size(px(28.0))
                        .line_height(px(33.0))
                        .font_weight(W6)
                        .text_color(ink)
                        .line_clamp(3).text_ellipsis()
                        .child(highlighted(&domain, s.query, ink)),
                )
                .child(div().h(px(8.0)))
                .child(
                    div()
                        .font_family(MONO)
                        .text_size(px(12.0))
                        .line_height(px(18.0))
                        .text_color(soft)
                        .line_clamp(3).text_ellipsis()
                        .child(highlighted(&format!("{domain}{path}"), s.query, ink)),
                )
                .into_any_element()
        }
        ContentType::Text => div()
            .font_family(SANS)
            .text_size(px(20.0))
            .line_height(px(28.0))
            .text_color(ink)
            .line_clamp(6).text_ellipsis()
            .child(highlighted(&clip.preview, s.query, ink))
            .into_any_element(),
        ContentType::Code => div()
            .flex()
            .flex_col()
            .children(split_lines(&clip.preview).into_iter().take(7).map(|l| code_line(l, 15.0, 24.0, ink, soft)))
            .into_any_element(),
        ContentType::Image => {
            let generated = clip.preview.starts_with("Image ") && clip.preview.contains('×');
            div()
                .flex()
                .flex_col()
                .child(sans(18.0, W6, ink).line_height(px(24.0)).line_clamp(3).text_ellipsis().child(if generated { "Image".to_string() } else { clip.preview.clone() }))
                .when_some(s.image_size, |d, (w, h)| d.child(div().h(px(4.0))).child(sans(12.0, W4, soft).child(format!("{w} × {h}"))))
                .into_any_element()
        }
        ContentType::Color => mono(28.0, W6, ink).line_height(px(33.0)).truncate().child(clip.preview.trim().to_string()).into_any_element(),
        ContentType::File => div()
            .flex()
            .flex_col()
            .child(glyph("file", 28.0, soft))
            .child(div().h(px(8.0)))
            .child(sans(18.0, W6, ink).line_height(px(24.0)).line_clamp(3).text_ellipsis().child(clip.preview.clone()))
            .child(div().h(px(4.0)))
            .child(sans(12.0, W4, soft).child(file_label(clip.byte_size, &clip.mime, &clip.preview)))
            .into_any_element(),
        // The glyph is in the media box.
        ContentType::Emoji => div().into_any_element(),
    }
}

/// The stage's surface: media, then meta, content and `actions`.
pub fn stage(s: &StageInput, width: f32, actions: AnyElement, t: &Theme) -> Div {
    div()
        .w(px(width))
        .h(px(s.height))
        .flex_none()
        .rounded(px(8.0))
        .overflow_hidden()
        .bg(t.stage)
        .text_color(t.stagefg)
        .flex()
        .children(media(s))
        .child(
            div()
                .flex_1()
                .min_w_0()
                .pt(px(16.0))
                .px(px(20.0))
                .pb(px(14.0))
                .flex()
                .flex_col()
                .child(meta(s, t))
                .child(div().h(px(10.0)))
                .child(div().flex_1().min_h_0().overflow_hidden().child(content(s, t)))
                .child(actions),
        )
}

/// A text button drawn in the stage's ink.
pub fn stage_btn(label: &str, keys: &str, t: &Theme) -> Div {
    let ink = t.stagefg;
    div()
        .h(px(30.0))
        .px(px(10.0))
        .flex()
        .items_center()
        .rounded(px(4.0))
        .min_w_0()
        .overflow_hidden()
        .child(
            div()
                .flex()
                .items_baseline()
                .gap(px(6.0))
                .min_w_0()
                .overflow_hidden()
                .child(sans(13.0, W4, ink).truncate().child(label.to_string()))
                .child(sans(12.0, W4, alpha(ink, 0.6)).flex_none().child(keys.to_string())),
        )
}
