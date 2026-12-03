//! The screenshot editor's model, layout, render and save path. Port of 0.5's
//! `shot/editor_model.dart`, `stroke.dart`, `editor_layout.dart` and `save_path.dart`; the render
//! (0.5's native shot_channel) is tiny-skia here.

use std::path::{Path, PathBuf};

/// Red, yellow, green, blue.
pub const COLOURS: [u32; 4] = [0xFF453A, 0xFFD60A, 0x32D74B, 0x0A84FF];
/// The highlighter's alpha, on screen and in the render.
pub const HIGHLIGHTER_ALPHA: f32 = 0.38;
pub const TOOLBAR: f32 = 52.0;
pub const PADDING: f32 = 12.0;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Tool {
    Pen,
    Highlighter,
}

/// One mark, in image pixels.
#[derive(Clone, Debug, PartialEq)]
pub struct Stroke {
    pub tool: Tool,
    pub colour: u32,
    pub width: f32,
    pub points: Vec<(f32, f32)>,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Status {
    Idle,
    Busy(String),
    Copied,
    Saved(String),
    ConfirmDiscard,
    Error(String),
}

/// The marks on a shot, in image pixels.
pub struct EditorModel {
    pub shot: (f32, f32),
    /// Canvas px per image px.
    pub scale: f32,
    pub tool: Tool,
    colour: [usize; 2],
    strokes: Vec<Stroke>,
    redo: Vec<Stroke>,
    current: Option<Vec<(f32, f32)>>,
    unsaved: bool,
    revision: u64,
    pub status: Status,
}

impl EditorModel {
    pub fn new(shot: (f32, f32), scale: f32) -> EditorModel {
        EditorModel {
            shot,
            scale,
            tool: Tool::Pen,
            colour: [0, 1],
            strokes: Vec::new(),
            redo: Vec::new(),
            current: None,
            unsaved: false,
            revision: 0,
            status: Status::Idle,
        }
    }

    fn slot(t: Tool) -> usize {
        if t == Tool::Pen { 0 } else { 1 }
    }

    pub fn colour_index(&self, t: Tool) -> usize {
        self.colour[Self::slot(t)]
    }

    /// 1–4: the current tool's colour; each tool keeps its own.
    pub fn set_colour(&mut self, i: usize) {
        self.colour[Self::slot(self.tool)] = i.min(COLOURS.len() - 1);
    }

    /// Pen 4 and highlighter 22 logical px on screen, whatever the scale.
    pub fn width_of(&self, t: Tool) -> f32 {
        (if t == Tool::Pen { 4.0 } else { 22.0 }) / self.scale
    }

    /// A canvas point in image pixels, clamped to the image.
    pub fn to_image(&self, x: f32, y: f32) -> (f32, f32) {
        ((x / self.scale).clamp(0.0, self.shot.0), (y / self.scale).clamp(0.0, self.shot.1))
    }

    fn stroke(&self, points: Vec<(f32, f32)>) -> Stroke {
        Stroke { tool: self.tool, colour: COLOURS[self.colour_index(self.tool)], width: self.width_of(self.tool), points }
    }

    pub fn begin(&mut self, x: f32, y: f32) {
        self.current = Some(vec![self.to_image(x, y)]);
    }

    pub fn extend(&mut self, x: f32, y: f32) {
        let p = self.to_image(x, y);
        if let Some(c) = self.current.as_mut() {
            c.push(p);
        }
    }

    pub fn end(&mut self) {
        let Some(c) = self.current.take() else { return };
        let s = self.stroke(c);
        self.strokes.push(s);
        self.redo.clear();
        self.changed();
        // A copy or save still rendering keeps its "busy".
        if !matches!(self.status, Status::Busy(_)) {
            self.status = Status::Idle;
        }
    }

    pub fn drawing(&self) -> bool {
        self.current.is_some()
    }

    fn changed(&mut self) {
        self.revision += 1;
        self.unsaved = true;
    }

    /// Bumped by every change to the marks: a copy or save takes the marks as of its start.
    pub fn revision(&self) -> u64 {
        self.revision
    }

    /// The finished strokes, then the one being drawn.
    pub fn strokes(&self) -> Vec<Stroke> {
        let mut out = self.strokes.clone();
        if let Some(c) = &self.current {
            out.push(self.stroke(c.clone()));
        }
        out
    }

    pub fn finished(&self) -> &[Stroke] {
        &self.strokes
    }

    pub fn can_undo(&self) -> bool {
        !self.strokes.is_empty()
    }

    pub fn undo(&mut self) {
        if let Some(s) = self.strokes.pop() {
            self.redo.push(s);
            self.changed();
        }
    }

    pub fn redo(&mut self) {
        if let Some(s) = self.redo.pop() {
            self.strokes.push(s);
            self.changed();
        }
    }

    /// Marks since the last copy or save.
    pub fn unsaved(&self) -> bool {
        self.unsaved
    }

    /// A copy or save took the marks as of `at`: marks made since stay unsaved.
    pub fn mark_taken(&mut self, status: Status, at: u64) {
        if at == self.revision {
            self.unsaved = false;
        }
        self.status = status;
    }
}

/// The editor's window and canvas for a shot on a monitor (logical px): at most 1200 × 800, or
/// 90% of the monitor; at least 640 × 240; the shot fits inside (never enlarged); centred.
/// ((x, y, w, h), canvas (w, h), scale)
pub fn editor_layout(shot: (f32, f32), monitor: (f32, f32, f32, f32)) -> ((f32, f32, f32, f32), (f32, f32), f32) {
    let (mx, my, mw, mh) = monitor;
    let max_w = 1200f32.min((mw * 0.9).floor());
    let max_h = 800f32.min((mh * 0.9).floor());
    let (avail_w, avail_h) = (max_w - 2.0 * PADDING, max_h - TOOLBAR - 2.0 * PADDING);
    let scale = 1f32.min(avail_w / shot.0).min(avail_h / shot.1);
    let canvas = (shot.0 * scale, shot.1 * scale);
    let w = 640f32.max((canvas.0 + 2.0 * PADDING).ceil());
    let h = 240f32.max((canvas.1 + TOOLBAR + 2.0 * PADDING).ceil());
    ((mx + ((mw - w) / 2.0).floor(), my + ((mh - h) / 2.0).floor(), w, h), canvas, scale)
}

/// Where Ctrl S saves: next to GNOME's `original` as "`<stem>` (annotated).png", "(annotated 2)", …;
/// with none, `<Pictures>\Screenshots\Screenshot From YYYY-MM-DD HH-MM-SS.png`, then
/// " (2)", ….
pub fn annotated_path(original: Option<&Path>, pictures: &Path, now: chrono::DateTime<chrono::Local>, exists: impl Fn(&Path) -> bool) -> PathBuf {
    if let Some(original) = original {
        let stem = original.file_stem().unwrap_or_default().to_string_lossy();
        let named = |n: u32| original.with_file_name(if n == 1 { format!("{stem} (annotated).png") } else { format!("{stem} (annotated {n}).png") });
        return (1..).map(named).find(|p| !exists(p)).unwrap_or_default();
    }
    let stem = now.format("Screenshot From %Y-%m-%d %H-%M-%S").to_string();
    let dir = pictures.join("Screenshots");
    let mut n = 1;
    loop {
        let path = dir.join(if n == 1 { format!("{stem}.png") } else { format!("{stem} ({n}).png") });
        if !exists(&path) {
            return path;
        }
        n += 1;
    }
}

/// The marks on the full-size shot, as the canvas draws them: one path a stroke, so a highlighter
/// never darkens itself. PNG out.
pub fn render(png: &[u8], strokes: &[Stroke]) -> Option<Vec<u8>> {
    use tiny_skia::{Color, LineCap, LineJoin, Paint, PathBuilder, Pixmap, Stroke as SkStroke, Transform};
    let img = image::load_from_memory(png).ok()?.to_rgba8();
    let (w, h) = img.dimensions();
    let mut pixmap = Pixmap::new(w, h)?;
    // tiny-skia holds premultiplied pixels.
    for (dst, src) in pixmap.pixels_mut().iter_mut().zip(img.pixels()) {
        let [r, g, b, a] = src.0;
        *dst = tiny_skia::ColorU8::from_rgba(r, g, b, a).premultiply();
    }
    for s in strokes {
        let Some(&(x0, y0)) = s.points.first() else { continue };
        let mut pb = PathBuilder::new();
        pb.move_to(x0, y0);
        if s.points.len() == 1 {
            pb.line_to(x0 + 0.01, y0); // one point: a dot
        }
        for &(x, y) in &s.points[1..] {
            pb.line_to(x, y);
        }
        let Some(path) = pb.finish() else { continue };
        let [_, r, g, b] = s.colour.to_be_bytes();
        let alpha = if s.tool == Tool::Pen { 1.0 } else { HIGHLIGHTER_ALPHA };
        let mut paint = Paint::default();
        paint.set_color(Color::from_rgba(r as f32 / 255.0, g as f32 / 255.0, b as f32 / 255.0, alpha)?);
        paint.anti_alias = true;
        let stroke = SkStroke {
            width: s.width,
            line_cap: if s.tool == Tool::Pen { LineCap::Round } else { LineCap::Square },
            line_join: LineJoin::Round,
            ..Default::default()
        };
        pixmap.stroke_path(&path, &paint, &stroke, Transform::identity(), None);
    }
    pixmap.encode_png().ok()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn white(w: u32, h: u32) -> Vec<u8> {
        let mut out = Vec::new();
        image::RgbaImage::from_pixel(w, h, image::Rgba([255, 255, 255, 255])).write_to(&mut std::io::Cursor::new(&mut out), image::ImageFormat::Png).unwrap();
        out
    }

    #[test]
    fn strokes_undo_redo_and_revisions() {
        let mut m = EditorModel::new((100.0, 50.0), 0.5);
        m.begin(10.0, 10.0);
        m.extend(400.0, 10.0); // clamped to the image
        m.end();
        assert_eq!(m.finished()[0].points, vec![(20.0, 20.0), (100.0, 20.0)]);
        assert_eq!(m.finished()[0].width, 8.0, "4 px on screen at half scale");
        assert!(m.unsaved());
        let rev = m.revision();
        m.mark_taken(Status::Copied, rev);
        assert!(!m.unsaved());
        m.undo();
        assert!(!m.can_undo() && m.unsaved());
        m.redo();
        assert!(m.can_undo());
        m.tool = Tool::Highlighter;
        m.set_colour(3);
        assert_eq!((m.colour_index(Tool::Highlighter), m.colour_index(Tool::Pen)), (3, 0));
    }

    #[test]
    fn layouts_fit_and_centre() {
        // A small shot isn't enlarged; the window is at least 640 × 240.
        let ((x, y, w, h), canvas, scale) = editor_layout((300.0, 100.0), (0.0, 0.0, 2560.0, 1400.0));
        assert_eq!((w, h, canvas, scale), (640.0, 240.0, (300.0, 100.0), 1.0));
        assert_eq!((x, y), (960.0, 580.0));
        // A big one fits 1200 × 800.
        let ((_, _, w, h), _, scale) = editor_layout((3840.0, 2160.0), (0.0, 0.0, 2560.0, 1400.0));
        assert!(w <= 1200.0 && h <= 800.0 && scale < 0.31);
    }

    #[test]
    fn save_paths_count_up() {
        let now = chrono::Local::now();
        let first = annotated_path(None, Path::new("P"), now, |_| false);
        assert!(first.to_string_lossy().ends_with(".png") && first.to_string_lossy().contains("Screenshots"));
        let second = annotated_path(None, Path::new("P"), now, |p| *p == first);
        assert!(second.to_string_lossy().ends_with(" (2).png"));
        let original = Path::new("S/Screenshot From 1.png");
        let beside = annotated_path(Some(original), Path::new("P"), now, |_| false);
        assert_eq!(beside, Path::new("S/Screenshot From 1 (annotated).png"));
        let again = annotated_path(Some(original), Path::new("P"), now, |p| *p == beside);
        assert_eq!(again, Path::new("S/Screenshot From 1 (annotated 2).png"));
    }

    #[test]
    fn renders_pen_and_highlighter() {
        let strokes = vec![
            Stroke { tool: Tool::Pen, colour: COLOURS[0], width: 4.0, points: vec![(2.0, 5.0), (18.0, 5.0)] },
            Stroke { tool: Tool::Highlighter, colour: COLOURS[3], width: 6.0, points: vec![(10.0, 15.0)] },
        ];
        let out = render(&white(20, 20), &strokes).unwrap();
        let img = image::load_from_memory(&out).unwrap().to_rgba8();
        let pen = img.get_pixel(10, 5).0;
        assert!(pen[0] > 240 && pen[1] < 100, "red pen: {pen:?}");
        let hl = img.get_pixel(10, 15).0;
        assert!(hl[2] > 200 && hl[0] < 200 && hl[0] > 100, "blue at 38% over white: {hl:?}");
        assert_eq!(img.get_pixel(1, 19).0, [255, 255, 255, 255], "untouched");
    }
}
