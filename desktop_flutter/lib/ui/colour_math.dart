import 'dart:math' as math;

import 'package:flutter/painting.dart';

import 'oklch.dart';

/// Colour detail's maths (plan 3 Call 6, design extract §3.8, S4).

int _r(Color c) => (c.r * 255).round();
int _g(Color c) => (c.g * 255).round();
int _b(Color c) => (c.b * 255).round();

String hexOf(Color c) =>
    '#${[_r(c), _g(c), _b(c)].map((v) => v.toRadixString(16).padLeft(2, '0')).join().toUpperCase()}';

/// v0.4.2's rgbToHsl: whole degrees and percents.
(int, int, int) _hsl(Color c) {
  final r = _r(c) / 255, g = _g(c) / 255, b = _b(c) / 255;
  final mx = math.max(r, math.max(g, b)), mn = math.min(r, math.min(g, b));
  final l = (mx + mn) / 2, d = mx - mn;
  var h = 0.0;
  final s = d == 0 ? 0.0 : d / (1 - (2 * l - 1).abs());
  if (d != 0) {
    h = mx == r ? ((g - b) / d) % 6 : mx == g ? (b - r) / d + 2 : (r - g) / d + 4;
    h *= 60;
    if (h < 0) h += 360;
  }
  return (h.round(), (s * 100).round(), (l * 100).round());
}

/// v0.4.2's hslToRgb.
Color _fromHsl(int h, int s, int l) {
  final sat = s / 100, light = l / 100;
  final ch = (1 - (2 * light - 1).abs()) * sat;
  final x = ch * (1 - ((h / 60) % 2 - 1).abs());
  final m = light - ch / 2;
  final (r, g, b) = h < 60
      ? (ch, x, 0.0)
      : h < 120
          ? (x, ch, 0.0)
          : h < 180
              ? (0.0, ch, x)
              : h < 240
                  ? (0.0, x, ch)
                  : h < 300
                      ? (x, 0.0, ch)
                      : (ch, 0.0, x);
  int v(double c) => ((c + m) * 255).round().clamp(0, 255);
  return Color.fromARGB(255, v(r), v(g), v(b));
}

/// HEX, RGB, HSL and OKLCH in Panel v2's style: `rgb(233 86 120)`,
/// `hsl(346 77% 63%)`, `oklch(66% 0.18 10)`.
({String hex, String rgb, String hsl, String oklch}) colourFormats(Color c) {
  final (h, s, l) = _hsl(c);
  final o = toOklch(c);
  return (
    hex: hexOf(c),
    rgb: 'rgb(${_r(c)} ${_g(c)} ${_b(c)})',
    hsl: 'hsl($h $s% $l%)',
    oklch: 'oklch(${(o.l * 100).round()}% ${o.c.toStringAsFixed(2)} ${(o.h ?? 0).round()})',
  );
}

/// v0.4.2's nine lightness steps (12…92) keeping hue and saturation, dark
/// to light; the colour itself takes its nearest step (P07-04).
List<({Color colour, bool self})> shades(Color c) {
  const steps = [12, 22, 32, 42, 52, 62, 72, 82, 92];
  final (h, s, l) = _hsl(c);
  var nearest = 0;
  for (var i = 1; i < steps.length; i++) {
    if ((steps[i] - l).abs() < (steps[nearest] - l).abs()) nearest = i;
  }
  return [
    for (final (i, v) in steps.indexed) i == nearest ? (colour: c, self: true) : (colour: _fromHsl(h, s, v), self: false),
  ];
}

double _lum(Color c) {
  double lin(int v) {
    final x = v / 255;
    return x <= 0.04045 ? x / 12.92 : math.pow((x + 0.055) / 1.055, 2.4).toDouble();
  }

  return 0.2126 * lin(_r(c)) + 0.7152 * lin(_g(c)) + 0.0722 * lin(_b(c));
}

/// The WCAG ratio, 1–21.
double contrastRatio(Color a, Color b) {
  final x = _lum(a), y = _lum(b);
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

/// Panel v2's words for WCAG's grades (S4).
String contrastGrade(double ratio) => ratio >= 7
    ? 'AAA'
    : ratio >= 4.5
        ? 'AA'
        : ratio >= 3
            ? 'large only'
            : 'fails';

/// A name for Copy as, from the HSL hue; gray under 10% saturation.
String hueName(Color c) {
  final (h, s, _) = _hsl(c);
  if (s < 10) return 'gray';
  const names = [
    (10, 'red'), (40, 'orange'), (50, 'amber'), (65, 'yellow'), (90, 'lime'), (150, 'green'), (180, 'teal'),
    (200, 'cyan'), (215, 'sky'), (240, 'blue'), (260, 'indigo'), (280, 'violet'), (300, 'purple'), (320, 'fuchsia'),
    (340, 'pink'), (355, 'rose'), (361, 'red'),
  ];
  return names.firstWhere((n) => h < n.$1).$2;
}

/// Copy as (S4): CSS, Flutter, Tailwind and GTK CSS.
List<(String, String)> copyAs(Color c) {
  final hex = hexOf(c), name = hueName(c);
  return [
    ('CSS', '--$name: $hex;'),
    ('Flutter', 'Color(0xFF${hex.substring(1)})'),
    ('Tailwind', 'bg-[$hex]'),
    ('GTK CSS', '@define-color $name $hex;'),
  ];
}
