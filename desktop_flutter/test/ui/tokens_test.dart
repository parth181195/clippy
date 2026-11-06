import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final c = ClippyColors.oled();

  test('meta text (t3) clears WCAG AA on the OLED background', () {
    expect(contrastOnBlack(c.ink(c.t3)), greaterThanOrEqualTo(4.5));
  });

  test('the 1 px selection outline clears the 3:1 non-text minimum', () {
    expect(contrastOnBlack(c.sel), greaterThanOrEqualTo(3.0));
  });

  test('OLED tokens are the design extract §2.1 values', () {
    expect((c.bg, c.card, c.pop, c.ring, c.stage, c.stagefg, c.ok, c.warn, c.warnt), (
      const Color(0xFF000000), const Color(0xFF0D0D10), const Color(0xFF111114), const Color(0xFFECECF1),
      const Color(0xFFECECF1), const Color(0xFF000000), const Color(0xFF4CB782), const Color(0xFFA55C5C),
      const Color(0xFFD99191),
    ));
    expect((c.t2, c.t3, c.hl, c.sf, c.bm), (0.72, 0.55, 0.13, 0.08, 0.36));
  });

  test('the theme is opaque black with no splash and carries the tokens', () {
    final t = clippyTheme(c);
    expect(t.scaffoldBackgroundColor, const Color(0xFF000000));
    expect(t.splashFactory, NoSplash.splashFactory);
    expect(t.extension<ClippyColors>(), same(c));
  });

  test('text styles use Ubuntu Sans with fallbacks and set the weight axis', () {
    final s = ClippyText.sans(14, weight: FontWeight.w600, height: 21);
    expect((s.fontFamily, s.fontSize, s.height, s.fontWeight), ('Ubuntu Sans', 14.0, 1.5, FontWeight.w600));
    expect(s.fontFamilyFallback, ['Adwaita Sans', 'Cantarell', 'sans-serif']);
    expect(s.fontVariations, [const FontVariation('wght', 600)]);
    expect(ClippyText.mono(13).fontFamily, 'Ubuntu Sans Mono');
    expect(ClippyText.sans(12, tabular: true).fontFeatures, [const FontFeature.tabularFigures()]);
  });
}
