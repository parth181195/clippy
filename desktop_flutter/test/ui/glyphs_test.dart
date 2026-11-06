import 'package:clippy_desktop/ui/glyphs.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('every glyph paints at 12, 14, 16, 20 and 28 without throwing', (t) async {
    await t.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: Wrap(children: [
        for (final g in Glyph.values)
          for (final s in [12.0, 14.0, 16.0, 20.0, 28.0]) ...[
            GlyphIcon(g, size: s, color: Colors.white),
            GlyphIcon(g, size: s, color: Colors.white, filled: true),
          ],
      ]),
    ));
    expect(t.takeException(), isNull);
    expect(find.byType(GlyphIcon), findsNWidgets(Glyph.values.length * 10));
    final box = t.getSize(find.byType(GlyphIcon).first);
    expect(box, const Size(12, 12));
  });
}
