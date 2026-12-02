//! Mosaic's packing (design extract §3.3): two rows of cards, 131 high, or 272 when a card spans
//! both, with a 40 px band. Port of 0.5's `layouts/mosaic_layout.dart`.

use clippy_core::model::{ClipDto, ContentType};

use crate::card::Density;

pub const CARD_H: f32 = 131.0;
pub const TALL_H: f32 = 272.0;
pub const BAND: f32 = 40.0;
pub const GAP: f32 = 10.0;
/// The divider after the pinned clips: 1 px with 6 px margins.
pub const DIVIDER_W: f32 = 13.0;

/// The card and tall heights: smaller under the incognito banner.
pub fn heights(short: bool) -> (f32, f32) {
    if short { (111.0, 232.0) } else { (CARD_H, TALL_H) }
}

/// Spans both rows: images taller than wide, and text over 120 characters.
pub fn tall(c: &ClipDto) -> bool {
    match c.content_type {
        ContentType::Image => matches!((c.thumb_width, c.thumb_height), (Some(w), Some(h)) if h > w),
        ContentType::Text => c.preview.chars().count() > 120,
        _ => false,
    }
}

/// A card's width in Mosaic.
pub fn width(c: &ClipDto, density: Density, short: bool) -> f32 {
    let t = tall(c);
    let w = match c.content_type {
        ContentType::Text => {
            if t { 280.0 } else { 300.0 }
        }
        ContentType::Code => 300.0,
        ContentType::Link | ContentType::File => 280.0,
        ContentType::Color | ContentType::Emoji => 160.0,
        ContentType::Image => match (c.thumb_width, c.thumb_height) {
            (Some(tw), Some(th)) if th > 0 => {
                let (card, tall_h) = heights(short);
                let body = (if t { tall_h } else { card }) - BAND;
                (tw as f32 / th as f32 * body).round().clamp(130.0, 460.0)
            }
            _ => 280.0,
        },
    };
    (w * density.scale()).round()
}

#[derive(Clone, Debug, PartialEq)]
pub struct Column {
    pub divider: bool,
    /// Indexes into the clip list: one tall card, or one or two small ones.
    pub items: Vec<usize>,
    pub tall: bool,
    pub width: f32,
    pub left: f32,
}

#[derive(Clone, Debug)]
pub struct MosaicLayout {
    pub columns: Vec<Column>,
    pub extent: f32,
}

impl MosaicLayout {
    /// Packs the clips into columns, densely and in list order: a small card fills the earliest
    /// hole above it. Pinned clips pack apart, with the divider column after them.
    pub fn compute(clips: &[ClipDto], density: Density, pad: f32, short: bool) -> MosaicLayout {
        let mut columns: Vec<Column> = Vec::new();
        let pack = |indexes: Vec<usize>, columns: &mut Vec<Column>| {
            let mut group: Vec<Column> = Vec::new();
            for i in indexes {
                if tall(&clips[i]) {
                    group.push(Column { divider: false, items: vec![i], tall: true, width: 0.0, left: 0.0 });
                    continue;
                }
                match group.iter_mut().find(|c| !c.tall && c.items.len() == 1) {
                    Some(hole) => hole.items.push(i),
                    None => group.push(Column { divider: false, items: vec![i], tall: false, width: 0.0, left: 0.0 }),
                }
            }
            columns.extend(group);
        };
        let pinned: Vec<usize> = (0..clips.len()).filter(|&i| clips[i].is_pinned).collect();
        let rest: Vec<usize> = (0..clips.len()).filter(|&i| !clips[i].is_pinned).collect();
        let (has_pinned, has_rest) = (!pinned.is_empty(), !rest.is_empty());
        pack(pinned, &mut columns);
        if has_pinned && has_rest {
            columns.push(Column { divider: true, items: vec![], tall: false, width: 0.0, left: 0.0 });
        }
        pack(rest, &mut columns);
        let mut x = pad;
        for col in &mut columns {
            col.width = if col.divider { DIVIDER_W } else { col.items.iter().map(|&i| width(&clips[i], density, short)).fold(0.0, f32::max) };
            col.left = x;
            x += col.width + GAP;
        }
        let extent = if columns.is_empty() { 2.0 * pad } else { x - GAP + pad };
        MosaicLayout { columns, extent }
    }

    pub fn column_of(&self, index: usize) -> Option<usize> {
        self.columns.iter().position(|c| c.items.contains(&index))
    }

    /// The scroll offset that shows `index`'s column, moving as little as possible.
    pub fn reveal(&self, index: usize, viewport: f32, offset: f32) -> f32 {
        let Some(c) = self.column_of(index) else { return offset };
        let col = &self.columns[c];
        let (left, right) = (col.left - 16.0, col.left + col.width + 16.0);
        let to = if left < offset {
            left
        } else if right > offset + viewport {
            right - viewport
        } else {
            offset
        };
        to.clamp(0.0, (self.extent - viewport).max(0.0))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn clip(t: ContentType, preview: &str, pinned: bool) -> ClipDto {
        ClipDto {
            id: 0,
            content_type: t,
            mime: "text/plain".into(),
            preview: preview.into(),
            source_app: None,
            source_device_name: None,
            is_favorite: false,
            is_pinned: pinned,
            created_at: 0,
            byte_size: 0,
            has_thumbnail: false,
            thumb_width: None,
            thumb_height: None,
            preview_title: None,
            has_favicon: false,
        }
    }

    #[test]
    fn packs_densely_in_order() {
        let long = "x".repeat(200);
        let clips = vec![
            clip(ContentType::Text, "a", false),
            clip(ContentType::Text, &long, false),
            clip(ContentType::Code, "b", false),
            clip(ContentType::Color, "#fff", false),
        ];
        let l = MosaicLayout::compute(&clips, Density::Comfortable, 16.0, false);
        // a and b share the first column (b fills the hole above it), the long text stands tall.
        assert_eq!(l.columns.iter().map(|c| c.items.clone()).collect::<Vec<_>>(), vec![vec![0, 2], vec![1], vec![3]]);
        assert_eq!(l.columns[0].width, 300.0);
        assert_eq!(l.columns[0].left, 16.0);
        assert_eq!(l.column_of(2), Some(0));
    }

    #[test]
    fn pinned_pack_apart() {
        let clips = vec![clip(ContentType::Text, "p", true), clip(ContentType::Text, "a", false), clip(ContentType::Text, "b", false)];
        let l = MosaicLayout::compute(&clips, Density::Comfortable, 16.0, false);
        assert_eq!(l.columns.len(), 3);
        assert!(l.columns[1].divider);
        assert_eq!(l.columns[2].items, vec![1, 2]);
    }
}
