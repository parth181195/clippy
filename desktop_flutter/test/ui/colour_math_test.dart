import 'package:clippy_desktop/ui/colour_math.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

const rose = Color(0xFFE95678);

void main() {
  test("formats in Panel v2's style (S4), computed", () {
    final f = colourFormats(rose);
    expect([f.hex, f.rgb, f.hsl, f.oklch], ['#E95678', 'rgb(233 86 120)', 'hsl(346 77% 63%)', 'oklch(66% 0.18 10)']);
  });

  test("shades: v0.4.2's nine lightness steps, dark to light, the colour in its nearest step (P07-04)", () {
    final s = shades(rose);
    String hex(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';
    expect([for (final x in s) hex(x.colour)],
        ['#360712', '#630D21', '#901330', '#BE193F', '#E32652', '#E95678', '#EF819A', '#F4AEBE', '#FADBE2']);
    expect([for (final x in s) x.self], [false, false, false, false, false, true, false, false, false]);
  });

  test('contrast on black and on white, graded (S4, P07-05)', () {
    expect(contrastRatio(rose, const Color(0xFF000000)).toStringAsFixed(1), '6.1');
    expect(contrastRatio(rose, const Color(0xFFFFFFFF)).toStringAsFixed(1), '3.5');
    expect([for (final r in [7.0, 6.9, 4.5, 4.4, 3.0, 2.9]) contrastGrade(r)],
        ['AAA', 'AA', 'AA', 'large only', 'large only', 'fails']);
  });

  test('names come from the hue, gray when unsaturated', () {
    expect(hueName(rose), 'rose');
    expect(hueName(const Color(0xFF7C7CFF)), 'indigo');
    expect(hueName(const Color(0xFF5BC0BE)), 'teal'); // hue 179
    expect(hueName(const Color(0xFF808080)), 'gray');
    expect(hueName(const Color(0xFFFF0000)), 'red');
  });

  test('copy as CSS, Flutter, Tailwind and GTK CSS (S4)', () {
    expect(copyAs(rose), [
      ('CSS', '--rose: #E95678;'),
      ('Flutter', 'Color(0xFFE95678)'),
      ('Tailwind', 'bg-[#E95678]'),
      ('GTK CSS', '@define-color rose #E95678;'),
    ]);
  });
}
