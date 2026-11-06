import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Panel v2's tokens (design extract §2.1). Colours of the chrome; content
/// brings its own. M2a ships OLED; M2b adds Dark, Light and the accent.
@immutable
class ClippyColors extends ThemeExtension<ClippyColors> {
  const ClippyColors({
    required this.bg,
    required this.card,
    required this.pop,
    required this.fg,
    required this.t2,
    required this.t3,
    required this.hl,
    required this.hv,
    required this.sf,
    required this.sel,
    required this.pri,
    required this.prifg,
    required this.ring,
    required this.stage,
    required this.stagefg,
    required this.stagebtn,
    required this.stagebtnfg,
    required this.stagering,
    required this.bm,
    required this.ok,
    required this.warn,
    required this.warnt,
  });

  factory ClippyColors.oled() => const ClippyColors(
        bg: Color(0xFF000000),
        card: Color(0xFF0D0D10),
        pop: Color(0xFF111114),
        fg: Color(0xFFECECF1),
        t2: 0.72,
        t3: 0.55,
        hl: 0.13,
        hv: 0.045,
        sf: 0.08,
        sel: Color.fromRGBO(236, 236, 241, 0.45),
        pri: Color(0xFFECECF1),
        prifg: Color(0xFF000000),
        ring: Color(0xFFECECF1),
        stage: Color(0xFFECECF1),
        stagefg: Color(0xFF000000),
        stagebtn: Color(0xFF000000),
        stagebtnfg: Color(0xFFECECF1),
        stagering: Color(0x00000000),
        bm: 0.36,
        ok: Color(0xFF4CB782),
        warn: Color(0xFFA55C5C),
        warnt: Color(0xFFD99191),
      );

  final Color bg, card, pop, fg;

  /// Ink alphas: secondary text, meta, hairlines, hover surface, selected surface.
  final double t2, t3, hl, hv, sf;
  final Color sel, pri, prifg, ring, stage, stagefg, stagebtn, stagebtnfg, stagering;

  /// How much of an app's colour goes into its card band.
  final double bm;
  final Color ok, warn, warnt;

  /// The ink colour at [alpha].
  Color ink(double alpha) => fg.withValues(alpha: alpha);

  static ClippyColors of(BuildContext context) => Theme.of(context).extension<ClippyColors>()!;

  @override
  ClippyColors copyWith() => this;

  @override
  ClippyColors lerp(ClippyColors? other, double t) => t < 0.5 || other == null ? this : other;
}

/// Ubuntu Sans and Ubuntu Sans Mono through fontconfig (§2.2), never bundled.
/// Both are variable fonts, so every style sets the weight axis as well.
abstract final class ClippyText {
  static const _sansFallback = ['Adwaita Sans', 'Cantarell', 'sans-serif'];
  static const _monoFallback = ['monospace'];

  /// [height] is the line height in px, as the designs give it.
  static TextStyle sans(double size,
          {double? height, FontWeight weight = FontWeight.w400, bool tabular = false, Color? color}) =>
      _style('Ubuntu Sans', _sansFallback, size, height, weight, tabular, color);

  static TextStyle mono(double size,
          {double? height, FontWeight weight = FontWeight.w400, bool tabular = false, Color? color}) =>
      _style('Ubuntu Sans Mono', _monoFallback, size, height, weight, tabular, color);

  static TextStyle _style(String family, List<String> fallback, double size, double? height, FontWeight weight,
          bool tabular, Color? color) =>
      TextStyle(
        fontFamily: family,
        fontFamilyFallback: fallback,
        fontSize: size,
        height: height == null ? null : height / size,
        fontWeight: weight,
        fontVariations: [FontVariation('wght', weight.value.toDouble())],
        fontFeatures: tabular ? const [FontFeature.tabularFigures()] : null,
        color: color,
        leadingDistribution: TextLeadingDistribution.even,
      );
}

/// The OLED theme: no ink splashes, no seeded tonal palette, v2's tokens.
ThemeData clippyTheme(ClippyColors c) => ThemeData(
      brightness: Brightness.dark,
      useMaterial3: true,
      scaffoldBackgroundColor: c.bg,
      canvasColor: c.bg,
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
      hoverColor: Colors.transparent,
      focusColor: Colors.transparent,
      dividerColor: c.ink(c.hl),
      textSelectionTheme: TextSelectionThemeData(cursorColor: c.ring, selectionColor: c.ink(0.22)),
      colorScheme: ColorScheme.dark(primary: c.fg, onPrimary: c.bg, surface: c.bg, onSurface: c.fg),
      extensions: [c],
    );

/// WCAG contrast ratio of [c], composited over black, against black.
double contrastOnBlack(Color c) {
  double linear(double v) => v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  final r = linear(c.r * c.a), g = linear(c.g * c.a), b = linear(c.b * c.a);
  final luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b;
  return (luminance + 0.05) / 0.05;
}

/// Plan 1's strip still uses these until plan 2a, Task 7 replaces it.
abstract final class Bone {
  static const color = Color(0xFFECECF1);
  static const primary = 1.0;
  static const content = 0.72;
  static const selected = 0.08;
  static const selectedOutline = 0.40;
}

Color bone(double alpha) => Bone.color.withValues(alpha: alpha);
