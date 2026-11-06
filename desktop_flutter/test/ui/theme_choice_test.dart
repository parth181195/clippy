import 'package:clippy_desktop/data/settings.dart';
import 'package:clippy_desktop/ui/theme_choice.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Auto follows the OS: OLED when dark, Light when light (Call 4)', () {
    const s = Settings(theme: 'auto', accent: '#ECECF1');
    expect(themeFor(s, Brightness.dark).bg, ClippyColors.oled().bg);
    expect(themeFor(s, Brightness.light).bg, ClippyColors.light().bg);
  });

  test('Dark, Light and OLED are fixed', () {
    for (final (t, bg) in [('dark', const Color(0xFF161618)), ('light', const Color(0xFFEFEFEB)), ('oled', const Color(0xFF000000))]) {
      expect(themeFor(Settings(theme: t, accent: '#ECECF1'), Brightness.dark).bg, bg, reason: t);
    }
  });

  test("without a 0.5 choice, Electron's default Coral and Bone mean no accent; Electron's other picks tint (Call 3)", () {
    for (final none in ['#ECECF1', '#E95678', '#e95678', '', 'junk']) {
      expect(themeFor(Settings(theme: 'oled', accent: none), Brightness.dark).ring, ClippyColors.oled().ring, reason: none);
    }
    expect(themeFor(const Settings(theme: 'oled', accent: '#5BC0BE'), Brightness.dark).ring, const Color(0xFF5BC0BE));
  });

  test("a 0.5 choice (ui_accent) wins, Coral included", () {
    expect(themeFor(const Settings(theme: 'oled', accent: '#ECECF1', uiAccent: '#E95678'), Brightness.dark).ring,
        const Color(0xFFE95678));
    expect(themeFor(const Settings(theme: 'oled', accent: '#5BC0BE', uiAccent: '#ECECF1'), Brightness.dark).ring,
        ClippyColors.oled().ring);
  });

  test('the presets are v0.4.2\'s values', () {
    expect(accentPresets.map((p) => '${p.name} ${p.hex}'),
        ['Bone #ECECF1', 'Coral #E95678', 'Indigo #7C7CFF', 'Teal #5BC0BE', 'Violet #C792EA']);
  });
}
