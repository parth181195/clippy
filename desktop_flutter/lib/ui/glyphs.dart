import 'package:flutter/widgets.dart';

/// Panel v2's 13 glyphs (design extract §2.7), painted from their SVG
/// geometry on a 16-unit box: stroke 1.4, round caps and joins, no fill
/// except the star's filled form. Painting them keeps icon files (and their
/// decoded bitmaps) out of memory.
enum Glyph { search, incog, settings, star, pin, phone, edit, trash, x, up, down, file, warn }

class GlyphIcon extends StatelessWidget {
  const GlyphIcon(this.glyph, {super.key, this.size = 16, this.color, this.filled = false, this.cutout});

  final Glyph glyph;
  final double size;
  final Color? color;

  /// The star as an indicator: filled.
  final bool filled;

  /// The settings knobs' fill: the surface behind them (X§2.7: `var(--bg)`).
  final Color? cutout;

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: size,
        child: CustomPaint(
          painter: _GlyphPainter(glyph, color ?? DefaultTextStyle.of(context).style.color ?? const Color(0xFFECECF1),
              filled, cutout ?? const Color(0xFF000000)),
        ),
      );
}

class _GlyphPainter extends CustomPainter {
  _GlyphPainter(this.glyph, this.color, this.filled, this.cutout);
  final Glyph glyph;
  final Color color;
  final bool filled;
  final Color cutout;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 16);
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    void line(List<double> p) {
      final path = Path()..moveTo(p[0], p[1]);
      for (var i = 2; i < p.length; i += 2) {
        path.lineTo(p[i], p[i + 1]);
      }
      canvas.drawPath(path, stroke);
    }

    void circle(double x, double y, double r) => canvas.drawCircle(Offset(x, y), r, stroke);
    switch (glyph) {
      case Glyph.search:
        circle(7, 7, 4.5);
        line([10.5, 10.5, 14, 14]);
      case Glyph.incog:
        circle(4.8, 10.8, 2.2);
        circle(11.2, 10.8, 2.2);
        line([7, 10.8, 9, 10.8]);
        line([1.5, 7.2, 14.5, 7.2]);
        line([4, 7.2, 5.3, 3.2, 10.7, 3.2, 12, 7.2]);
      case Glyph.settings:
        line([2, 4, 14, 4]);
        line([2, 8, 14, 8]);
        line([2, 12, 14, 12]);
        final knob = Paint()..color = cutout;
        for (final (x, y) in [(5.0, 4.0), (10.5, 8.0), (6.5, 12.0)]) {
          canvas.drawCircle(Offset(x, y), 1.7, knob);
          circle(x, y, 1.7);
        }
      case Glyph.star:
        final p = Path()
          ..moveTo(8, 2.2)
          ..lineTo(9.75, 5.9)
          ..lineTo(13.75, 6.35)
          ..lineTo(10.75, 9.1)
          ..lineTo(11.6, 13.05)
          ..lineTo(8, 11.05)
          ..lineTo(4.4, 13.05)
          ..lineTo(5.25, 9.1)
          ..lineTo(2.25, 6.35)
          ..lineTo(6.25, 5.9)
          ..close();
        if (filled) canvas.drawPath(p, Paint()..color = color);
        canvas.drawPath(p, stroke);
      case Glyph.pin:
        line([5.5, 2, 10.5, 2]);
        line([6.6, 2, 6.6, 5.8, 4.5, 9, 11.5, 9, 9.4, 5.8, 9.4, 2]);
        line([8, 9, 8, 14]);
      case Glyph.phone:
        canvas.drawRRect(RRect.fromLTRBR(4.5, 1.5, 11.5, 14.5, const Radius.circular(1.5)), stroke);
        line([7, 12, 9, 12]);
      case Glyph.edit:
        canvas.drawPath(
            Path()
              ..moveTo(3, 13)
              ..lineTo(3.8, 10)
              ..lineTo(10.5, 3.3)
              ..lineTo(12.7, 5.5)
              ..lineTo(6, 12.2)
              ..close(),
            stroke);
      case Glyph.trash:
        line([2.5, 4.5, 13.5, 4.5]);
        line([6.2, 4.5, 6.2, 2.8, 9.8, 2.8, 9.8, 4.5]);
        line([4, 4.5, 4.7, 13.5, 11.3, 13.5, 12, 4.5]);
      case Glyph.x:
        line([4, 4, 12, 12]);
        line([12, 4, 4, 12]);
      case Glyph.up:
        line([8, 13, 8, 3]);
        line([4, 7, 8, 3, 12, 7]);
      case Glyph.down:
        line([8, 3, 8, 13]);
        line([4, 9, 8, 13, 12, 9]);
      case Glyph.file:
        canvas.drawPath(
            Path()
              ..moveTo(4, 1.5)
              ..lineTo(9, 1.5)
              ..lineTo(12, 4.5)
              ..lineTo(12, 14.5)
              ..lineTo(4, 14.5)
              ..close(),
            stroke);
        line([9, 1.5, 9, 4.5, 12, 4.5]);
      case Glyph.warn:
        circle(8, 8, 6);
        line([8, 4.8, 8, 8.4]);
        line([8, 10.8, 8, 11]);
    }
  }

  @override
  bool shouldRepaint(_GlyphPainter old) =>
      old.glyph != glyph || old.color != color || old.filled != filled || old.cutout != cutout;
}
