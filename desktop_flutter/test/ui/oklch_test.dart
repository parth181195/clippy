import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:clippy_desktop/ui/oklch.dart';
import 'package:flutter_test/flutter_test.dart';

Color hex(String h) => Color(0xFF000000 | int.parse(h.substring(1), radix: 16));
List<int> rgb(Color c) => [(c.r * 255).round(), (c.g * 255).round(), (c.b * 255).round()];

void main() {
  // Rendered by Chromium (Playwright): CSS `color-mix(in oklch, <app> N%, <card>)`
  // and `oklch(0.55 0.12 h)`, painted to a canvas and read back as sRGB.
  final fixtures = jsonDecode(File('test/ui/oklch_fixtures.json').readAsStringSync()) as Map<String, dynamic>;

  test("mixOklch matches Chromium's color-mix within 2 per channel", () {
    for (final m in (fixtures['mixes'] as List).cast<Map<String, dynamic>>()) {
      final got = rgb(mixOklch(hex(m['app'] as String), hex(m['card'] as String), (m['amount'] as num).toDouble()));
      final want = [m['r'] as int, m['g'] as int, m['b'] as int];
      for (var i = 0; i < 3; i++) {
        expect((got[i] - want[i]).abs(), lessThanOrEqualTo(2), reason: '$m → $got');
      }
    }
  });

  test("fromOklch matches Chromium's oklch() within 2 per channel", () {
    for (final o in (fixtures['oklch'] as List).cast<Map<String, dynamic>>()) {
      final got = rgb(fromOklch((o['l'] as num).toDouble(), (o['c'] as num).toDouble(), (o['h'] as num).toDouble()));
      final want = [o['r'] as int, o['g'] as int, o['b'] as int];
      for (var i = 0; i < 3; i++) {
        expect((got[i] - want[i]).abs(), lessThanOrEqualTo(2), reason: '$o → $got');
      }
    }
  });
}
