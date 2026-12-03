//! Where each card sits in the Cards strip (design extract §2.3, §3.2.1), computed from the rows
//! alone, so keeping the selection in view never waits for layout. Port of 0.5's
//! `panel/strip_layout.dart`.

use clippy_core::model::{ClipDto, ContentType};

use crate::card::Density;
use crate::stage::stage_width;

/// The strip's side padding and the gap between cards.
pub const STRIP_PAD: f32 = 16.0;
pub const CARD_GAP: f32 = 12.0;
/// The pinned group's closing hairline: 1 px with 4 px margins, then a gap.
pub const HAIRLINE_SLOT: f32 = 4.0 + 1.0 + 4.0 + CARD_GAP;
/// A card body's height in Cards (272 − the 48 px band).
pub const CARD_BODY_HEIGHT: f32 = 224.0;

pub fn card_width(c: &ClipDto, density: Density) -> f32 {
    let base = match c.content_type {
        ContentType::Text | ContentType::Link => 248.0,
        ContentType::Code => 280.0,
        ContentType::Color | ContentType::Emoji => 180.0,
        ContentType::File => 220.0,
        ContentType::Image => match (c.thumb_width, c.thumb_height) {
            (Some(w), Some(h)) if w > 0 && h > 0 => (w as f32 / h as f32 * CARD_BODY_HEIGHT).round().clamp(150.0, 460.0),
            _ => 248.0,
        },
    };
    (base * density.scale()).round()
}

/// How far outside the view a card is still built, as 0.5's lists (Flutter's cache extent).
pub const OVERSCAN: f32 = 250.0;

/// Whether `start..start + size` is in the view at `offset`, or near enough to be built. The rest of a
/// list is an empty box of its size: a long history then costs a frame no more than a short one.
pub fn near(start: f32, size: f32, offset: f32, viewport: f32) -> bool {
    start + size >= offset - OVERSCAN && start <= offset + viewport + OVERSCAN
}

pub struct StripLayout {
    pub lefts: Vec<f32>,
    pub widths: Vec<f32>,
    /// The index of the last pinned clip when a hairline follows it.
    pub hairline_after: Option<usize>,
    /// The strip's whole scrollable width.
    pub extent: f32,
}

impl StripLayout {
    /// `stage_index` is the clip drawn as the stage, at the stage's width.
    pub fn compute(clips: &[ClipDto], stage_index: Option<usize>, panel_width: f32, density: Density) -> StripLayout {
        let last_pinned = clips.iter().take_while(|c| c.is_pinned).count().checked_sub(1);
        let hairline = last_pinned.filter(|&i| i + 1 < clips.len());
        let (mut lefts, mut widths) = (Vec::with_capacity(clips.len()), Vec::with_capacity(clips.len()));
        let mut x = STRIP_PAD;
        for (i, c) in clips.iter().enumerate() {
            let w = if Some(i) == stage_index { stage_width(panel_width) } else { card_width(c, density) };
            lefts.push(x);
            widths.push(w);
            x += w + CARD_GAP;
            if Some(i) == hairline {
                x += HAIRLINE_SLOT;
            }
        }
        let extent = if clips.is_empty() { 2.0 * STRIP_PAD } else { x - CARD_GAP + STRIP_PAD };
        StripLayout { lefts, widths, hairline_after: hairline, extent }
    }

    /// The smallest scroll offset change that shows item `index` with the strip's padding.
    pub fn reveal(&self, index: usize, viewport: f32, offset: f32) -> f32 {
        let left = self.lefts[index] - STRIP_PAD;
        let right = self.lefts[index] + self.widths[index] + STRIP_PAD;
        let next = if left < offset {
            left
        } else if right > offset + viewport {
            right - viewport
        } else {
            offset
        };
        next.clamp(0.0, (self.extent - viewport).max(0.0))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn clip(t: ContentType, pinned: bool, size: Option<(u32, u32)>) -> ClipDto {
        ClipDto {
            id: 0,
            content_type: t,
            mime: "text/plain".into(),
            preview: String::new(),
            source_app: None,
            source_device_name: None,
            is_favorite: false,
            is_pinned: pinned,
            created_at: 0,
            byte_size: 0,
            has_thumbnail: false,
            thumb_width: size.map(|s| s.0),
            thumb_height: size.map(|s| s.1),
            preview_title: None,
            has_favicon: false,
        }
    }

    #[test]
    fn widths_by_type_and_image_aspect() {
        let d = Density::Comfortable;
        assert_eq!(card_width(&clip(ContentType::Code, false, None), d), 280.0);
        assert_eq!(card_width(&clip(ContentType::Image, false, Some((1080, 2400))), d), 150.0);
        assert_eq!(card_width(&clip(ContentType::Image, false, Some((1280, 400))), d), 460.0);
        assert_eq!(card_width(&clip(ContentType::Text, false, None), Density::Compact), 218.0);
    }

    #[test]
    fn builds_what_is_in_view() {
        assert!(near(0.0, 248.0, 0.0, 1000.0));
        assert!(near(1000.0, 248.0, 0.0, 1000.0), "just past the edge");
        assert!(!near(1300.0, 248.0, 0.0, 1000.0));
        assert!(near(900.0, 248.0, 1200.0, 1000.0), "partly in view");
        assert!(!near(600.0, 248.0, 1200.0, 1000.0));
        // Wider than the view.
        assert!(near(0.0, 3000.0, 1000.0, 500.0));
    }

    #[test]
    fn hairline_and_stage() {
        let clips = vec![clip(ContentType::Link, true, None), clip(ContentType::Text, false, None), clip(ContentType::Text, false, None)];
        let l = StripLayout::compute(&clips, Some(1), 1920.0, Density::Comfortable);
        assert_eq!(l.hairline_after, Some(0));
        assert_eq!(l.widths[1], 620.0);
        assert_eq!(l.lefts[1], STRIP_PAD + 248.0 + CARD_GAP + HAIRLINE_SLOT);
        assert_eq!(StripLayout::compute(&clips, Some(1), 1440.0, Density::Comfortable).widths[1], 520.0);
        // All pinned: no hairline.
        let all = vec![clip(ContentType::Text, true, None)];
        assert_eq!(StripLayout::compute(&all, None, 1920.0, Density::Comfortable).hairline_after, None);
    }

    #[test]
    fn reveal_scrolls_as_little_as_possible() {
        let clips: Vec<_> = (0..10).map(|_| clip(ContentType::Text, false, None)).collect();
        let l = StripLayout::compute(&clips, None, 1000.0, Density::Comfortable);
        assert_eq!(l.reveal(0, 1000.0, 0.0), 0.0);
        let r = l.reveal(9, 1000.0, 0.0);
        assert!((l.lefts[9] + l.widths[9] + STRIP_PAD - r - 1000.0).abs() < 0.01);
    }
}
