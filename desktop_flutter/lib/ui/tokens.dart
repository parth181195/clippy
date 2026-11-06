import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Bone on black: the only chrome colour (spec §6, Claude Design brief §3).
/// Colour comes from clip content and from state, never from the chrome.
abstract final class Bone {
  static const color = Color(0xFFECECF1);

  /// Opacity steps. Meta text never goes below 50% (WCAG AA on #000).
  static const primary = 1.0;
  static const content = 0.72;
  static const meta = 0.55;
  static const hairline = 0.14;
  static const hover = 0.045;
  static const selected = 0.08;
  static const selectedOutline = 0.40;
}

Color bone(double alpha) => Bone.color.withValues(alpha: alpha);

/// WCAG contrast ratio of [c], composited over black, against black.
double contrastOnBlack(Color c) {
  double linear(double v) =>
      v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  final r = linear(c.r * c.a), g = linear(c.g * c.a), b = linear(c.b * c.a);
  final luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b;
  return (luminance + 0.05) / 0.05;
}

/// The OLED theme: opaque black, Bone ink, and none of Material's defaults
/// (no ink splashes, no seeded tonal palette).
ThemeData clippyTheme() => ThemeData(
      brightness: Brightness.dark,
      useMaterial3: true,
      scaffoldBackgroundColor: const Color(0xFF000000),
      canvasColor: const Color(0xFF000000),
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
      hoverColor: bone(Bone.hover),
      dividerColor: bone(Bone.hairline),
      colorScheme: const ColorScheme.dark(
        primary: Bone.color,
        onPrimary: Color(0xFF000000),
        surface: Color(0xFF000000),
        onSurface: Bone.color,
      ),
    );
