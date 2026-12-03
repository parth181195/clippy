//! Where the panel opens. Port of 0.5's `panel/geometry.dart` (v0.4.2 `panel-geometry.ts`).

/// Height of the top/bottom strip and width of the left/right column, in logical pixels.
pub const PANEL_STRIP_HEIGHT: f32 = 380.0;
pub const PANEL_COLUMN_WIDTH: f32 = 420.0;

/// In X11 pixels.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Rect {
    pub x: i32,
    pub y: i32,
    pub w: i32,
    pub h: i32,
}

impl Rect {
    pub const fn new(x: i32, y: i32, w: i32, h: i32) -> Rect {
        Rect { x, y, w, h }
    }

    /// Twice the centre, to stay whole.
    fn centre2(self) -> (i64, i64) {
        (2 * self.x as i64 + self.w as i64, 2 * self.y as i64 + self.h as i64)
    }

    /// Squared distance from a point to the nearest point of this (0 inside it).
    fn distance2(self, (px, py): (i32, i32)) -> i64 {
        let dx = (self.x - px).max(px - (self.x + self.w)).max(0) as i64;
        let dy = (self.y - py).max(py - (self.y + self.h)).max(0) as i64;
        dx * dx + dy * dy
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Display {
    pub id: usize,
    pub bounds: Rect,
    pub primary: bool,
}

/// Full-width strips top/bottom, 420 px columns left/right, flush with the edge. Anything unknown
/// is bottom.
pub fn panel_bounds(position: &str, b: Rect, scale: f32) -> Rect {
    let strip = (PANEL_STRIP_HEIGHT * scale).round() as i32;
    let column = (PANEL_COLUMN_WIDTH * scale).round() as i32;
    match position {
        "top" => Rect::new(b.x, b.y, b.w, strip),
        "left" => Rect::new(b.x, b.y, column, b.h),
        "right" => Rect::new(b.x + b.w - column, b.y, column, b.h),
        _ => Rect::new(b.x, b.y + b.h - strip, b.w, strip),
    }
}

/// The display the panel opens on:
///  1. the shell's monitor: the display whose centre is nearest its centre;
///  2. the cursor: the display containing it, else the nearest one;
///  3. the primary display.
pub fn pick_display(all: &[Display], shell: Option<Rect>, cursor: Option<(i32, i32)>) -> Option<(Display, &'static str)> {
    if let Some(s) = shell {
        let (cx, cy) = s.centre2();
        let d = all.iter().min_by_key(|d| {
            let (x, y) = d.bounds.centre2();
            (x - cx) * (x - cx) + (y - cy) * (y - cy)
        })?;
        return Some((*d, "shell"));
    }
    if let Some(c) = cursor {
        return Some((*all.iter().min_by_key(|d| d.bounds.distance2(c))?, "cursor"));
    }
    Some((*all.iter().find(|d| d.primary).or(all.first())?, "primary"))
}

#[cfg(test)]
mod tests {
    use super::*;

    const BIG: Display = Display { id: 0, bounds: Rect::new(0, 0, 2560, 1440), primary: true };
    const SIDE: Display = Display { id: 1, bounds: Rect::new(2560, 0, 1920, 1080), primary: false };

    #[test]
    fn the_panel_is_as_wide_as_its_monitor() {
        assert_eq!(panel_bounds("bottom", BIG.bounds, 1.0), Rect::new(0, 1060, 2560, 380));
        assert_eq!(panel_bounds("bottom", SIDE.bounds, 1.0), Rect::new(2560, 700, 1920, 380));
        assert_eq!(panel_bounds("top", SIDE.bounds, 1.0), Rect::new(2560, 0, 1920, 380));
        assert_eq!(panel_bounds("left", SIDE.bounds, 1.0), Rect::new(2560, 0, 420, 1080));
        assert_eq!(panel_bounds("right", SIDE.bounds, 1.0), Rect::new(4060, 0, 420, 1080));
        assert_eq!(panel_bounds("sideways", BIG.bounds, 1.0), Rect::new(0, 1060, 2560, 380));
        assert_eq!(panel_bounds("bottom", Rect::new(0, 0, 3840, 2160), 2.0), Rect::new(0, 1400, 3840, 760));
    }

    #[test]
    fn the_shells_monitor_wins_then_the_cursor_then_the_primary() {
        let all = [BIG, SIDE];
        assert_eq!(pick_display(&all, Some(SIDE.bounds), Some((10, 10))), Some((SIDE, "shell")));
        // The shell's logical size can differ from X11's: the nearest centre is the one.
        assert_eq!(pick_display(&all, Some(Rect::new(2560, 0, 1536, 864)), None), Some((SIDE, "shell")));
        assert_eq!(pick_display(&all, None, Some((2600, 5))), Some((SIDE, "cursor")));
        assert_eq!(pick_display(&all, None, Some((3000, 1200))), Some((SIDE, "cursor")));
        assert_eq!(pick_display(&[SIDE, BIG], None, None), Some((BIG, "primary")));
        assert_eq!(pick_display(&[SIDE], None, None), Some((SIDE, "primary")));
        assert_eq!(pick_display(&[], None, Some((0, 0))), None);
    }
}
