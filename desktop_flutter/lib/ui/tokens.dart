import 'package:flutter/material.dart';

import 'oklch.dart';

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

  factory ClippyColors.dark() => ClippyColors.oled().copyWith(
        bg: const Color(0xFF161618),
        card: const Color(0xFF222226),
        pop: const Color(0xFF2A2A2E),
        t3: 0.6,
        warnt: const Color(0xFFE09C9C),
      );

  factory ClippyColors.light() => const ClippyColors(
        bg: Color(0xFFEFEFEB),
        card: Color(0xFFFFFFFF),
        pop: Color(0xFFFFFFFF),
        fg: Color(0xFF1C1C20),
        t2: 0.8,
        t3: 0.64,
        hl: 0.14,
        hv: 0.04,
        sf: 0.06,
        sel: Color.fromRGBO(28, 28, 32, 0.5),
        pri: Color(0xFF1C1C20),
        prifg: Color(0xFFF6F6F3),
        ring: Color(0xFF1C1C20),
        stage: Color(0xFF1C1C20),
        stagefg: Color(0xFFF6F6F3),
        stagebtn: Color(0xFFF6F6F3),
        stagebtnfg: Color(0xFF1C1C20),
        stagering: Color(0x00000000),
        bm: 0.18,
        ok: Color(0xFF2E8A5A),
        warn: Color(0xFFA55C5C),
        warnt: Color(0xFF8E3B3B),
      );

  /// An accent tints the caret, focus ring, tab underline, selection, the
  /// stage's ring, and the one filled button (X T3); the stage's Paste takes
  /// a darker shade. Too close to the background (< 3:1), the ring and
  /// outlines keep the ink (P03-18). Text on the fill turns dark when the
  /// accent is light.
  ClippyColors withAccent(Color accent) {
    final fillInk = accent.computeLuminance() > 0.18 ? const Color(0xFF000000) : const Color(0xFFFFFFFF);
    final o = toOklch(accent);
    final shade = fromOklch(0.42, o.c.clamp(0.0, 0.14), o.h);
    final readable = contrast(accent, bg) >= 3.0;
    return copyWith(
      ring: readable ? accent : fg,
      sel: readable ? accent : sel,
      stagering: readable ? accent : const Color(0x00000000),
      pri: accent,
      prifg: fillInk,
      stagebtn: shade,
      stagebtnfg: const Color(0xFFFFFFFF),
    );
  }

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
  ClippyColors copyWith({
    Color? bg,
    Color? card,
    Color? pop,
    Color? fg,
    double? t2,
    double? t3,
    Color? sel,
    Color? pri,
    Color? prifg,
    Color? ring,
    Color? stagebtn,
    Color? stagebtnfg,
    Color? stagering,
    Color? warnt,
  }) =>
      ClippyColors(
        bg: bg ?? this.bg,
        card: card ?? this.card,
        pop: pop ?? this.pop,
        fg: fg ?? this.fg,
        t2: t2 ?? this.t2,
        t3: t3 ?? this.t3,
        hl: hl,
        hv: hv,
        sf: sf,
        sel: sel ?? this.sel,
        pri: pri ?? this.pri,
        prifg: prifg ?? this.prifg,
        ring: ring ?? this.ring,
        stage: stage,
        stagefg: stagefg,
        stagebtn: stagebtn ?? this.stagebtn,
        stagebtnfg: stagebtnfg ?? this.stagebtnfg,
        stagering: stagering ?? this.stagering,
        bm: bm,
        ok: ok,
        warn: warn,
        warnt: warnt ?? this.warnt,
      );

  @override
  ClippyColors lerp(ClippyColors? other, double t) => t < 0.5 || other == null ? this : other;
}

/// Ubuntu Sans and Ubuntu Sans Mono through fontconfig (§2.2), never bundled.
/// Both are variable fonts, so every style sets the weight axis as well.
abstract final class ClippyText {
  static const _sansFallback = ['Adwaita Sans', 'Cantarell', 'sans-serif', 'Noto Color Emoji'];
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
      brightness: c.bg.computeLuminance() > 0.5 ? Brightness.light : Brightness.dark,
      useMaterial3: true,
      scaffoldBackgroundColor: c.bg,
      canvasColor: c.bg,
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
      hoverColor: Colors.transparent,
      focusColor: Colors.transparent,
      dividerColor: c.ink(c.hl),
      textSelectionTheme: TextSelectionThemeData(cursorColor: c.ring, selectionColor: c.ink(0.22)),
      colorScheme: (c.bg.computeLuminance() > 0.5 ? const ColorScheme.light() : const ColorScheme.dark())
          .copyWith(primary: c.fg, onPrimary: c.bg, surface: c.bg, onSurface: c.fg),
      extensions: [c],
    );

/// WCAG contrast ratio of [c], composited over black, against black.
double contrastOnBlack(Color c) => contrast(Color.alphaBlend(c, const Color(0xFF000000)), const Color(0xFF000000));

/// WCAG contrast ratio of two opaque colours.
double contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return ((la > lb ? la : lb) + 0.05) / ((la > lb ? lb : la) + 0.05);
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
