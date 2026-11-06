import 'package:flutter/material.dart' show Brightness, Color;

import '../data/settings.dart';
import '../panel/clip_meta.dart' show parseCssColor;
import 'tokens.dart';

/// The accent presets: v0.4.2's values, so a choice saved by either app means
/// the same colour (P03-17). Bone is no accent at all.
const accentPresets = <({String name, String hex})>[
  (name: 'Bone', hex: '#ECECF1'),
  (name: 'Coral', hex: '#E95678'),
  (name: 'Indigo', hex: '#7C7CFF'),
  (name: 'Teal', hex: '#5BC0BE'),
  (name: 'Violet', hex: '#C792EA'),
];

/// The panel's colours for [s] (plan 2b Calls 3 and 4): Auto follows the OS
/// live, OLED when dark and Light when light.
ClippyColors themeFor(Settings s, Brightness platform) {
  final base = switch (s.theme) {
    'dark' => ClippyColors.dark(),
    'light' => ClippyColors.light(),
    'oled' => ClippyColors.oled(),
    _ => platform == Brightness.light ? ClippyColors.light() : ClippyColors.oled(),
  };
  final accent = accentColour(s);
  return accent == null ? base : base.withAccent(accent);
}

/// The accent in effect, or null for none (Bone).
Color? accentColour(Settings s) {
  final chosen = s.uiAccent;
  final hex = (chosen ?? s.accent).trim().toUpperCase();
  if (hex == '#ECECF1') return null;
  // Electron's default, written into every saved row: not a choice.
  if (chosen == null && hex == '#E95678') return null;
  if (!RegExp(r'^#[0-9A-F]{6}$').hasMatch(hex)) return null;
  return parseCssColor(hex);
}

/// The accent shown as chosen: Bone when there's none.
String currentAccentHex(Settings s) {
  final c = accentColour(s);
  if (c == null) return '#ECECF1';
  final v = c.toARGB32() & 0xFFFFFF;
  return '#${v.toRadixString(16).padLeft(6, '0').toUpperCase()}';
}

/// OLED, Dark or Light after Auto follows the OS.
String resolvedTheme(Settings s, Brightness platform) => switch (s.theme) {
      'dark' || 'light' || 'oled' => s.theme,
      _ => platform == Brightness.light ? 'light' : 'oled',
    };

/// The panel's background opacity (plan 2b Call 10): 92% when the window got
/// an RGBA visual at start, translucency is on, and the theme isn't OLED.
double panelOpacity(Settings s, Brightness platform, {required bool rgbaWindow}) =>
    rgbaWindow && s.windowTransparent && resolvedTheme(s, platform) != 'oled' ? 0.92 : 1;

/// Whether the next start should ask for an RGBA visual: OLED never needs one.
bool wantsTranslucency(Settings s) => s.windowTransparent && s.theme != 'oled';
