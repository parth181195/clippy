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
    expect(s.fontFamilyFallback, ['Adwaita Sans', 'Cantarell', 'sans-serif', 'Noto Color Emoji']);
    expect(s.fontVariations, [const FontVariation('wght', 600)]);
    expect(ClippyText.mono(13).fontFamily, 'Ubuntu Sans Mono');
    expect(ClippyText.sans(12, tabular: true).fontFeatures, [const FontFeature.tabularFigures()]);
  });

  // Review Focus 2: every text token on Light clears AA; meta does on cards too.
  test('Light text tokens clear 4.5:1 on its background and its cards', () {
    final l = ClippyColors.light();
    for (final bg in [l.bg, l.card]) {
      for (final a in [1.0, l.t2, l.t3]) {
        expect(contrast(Color.alphaBlend(l.ink(a), bg), bg), greaterThanOrEqualTo(4.5), reason: 'alpha $a on $bg');
      }
    }
    expect((l.bg, l.card, l.stage, l.stagefg, l.bm), (const Color(0xFFEFEFEB), const Color(0xFFFFFFFF),
        const Color(0xFF1C1C20), const Color(0xFFF6F6F3), 0.18));
  });

  test('Dark is the design extract §2.1 values', () {
    final d = ClippyColors.dark();
    expect((d.bg, d.card, d.pop, d.t3, d.warnt), (const Color(0xFF161618), const Color(0xFF222226),
        const Color(0xFF2A2A2E), 0.6, const Color(0xFFE09C9C)));
  });

  test('an accent tints the ring, outline, primary and stage ring, with a darker stage button (T3)', () {
    const blue = Color(0xFF6FB4E6);
    final a = ClippyColors.oled().withAccent(blue);
    expect((a.ring, a.sel, a.pri, a.stagering), (blue, blue, blue, blue));
    expect(a.stagebtnfg, const Color(0xFFFFFFFF));
    expect(contrast(a.stagebtn, a.stage), greaterThan(3.0));
    expect(a.prifg, const Color(0xFF000000)); // a light accent takes dark text
  });

  test('an accent too close to the background falls back to the ink (P03-18)', () {
    final a = ClippyColors.oled().withAccent(const Color(0xFF101018));
    expect((a.ring, a.stagering), (ClippyColors.oled().fg, const Color(0x00000000)));
  });
}
