import 'package:flutter/material.dart';

import '../ui/theme_choice.dart';
import 'controls.dart';
import 'sections.dart';
import 'settings_view.dart';

/// Settings → Layout (P03-09, P03-15–P03-20): the layout, density, theme,
/// accent, position and translucency. All but position and translucency
/// apply at once.
class LayoutSection extends StatefulWidget {
  const LayoutSection({super.key, required this.deps});
  final SettingsDeps deps;

  @override
  State<LayoutSection> createState() => _LayoutSectionState();
}

class _LayoutSectionState extends State<LayoutSection> {
  bool _badHex = false;

  SettingsDeps get d => widget.deps;

  void _customHex(String raw) {
    final v = raw.trim().toUpperCase();
    final hex = v.startsWith('#') ? v : '#$v';
    final ok = RegExp(r'^#[0-9A-F]{6}$').hasMatch(hex);
    setState(() => _badHex = !ok);
    if (ok) d.store.update((s) => s.copyWith(uiAccent: hex));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: d.store,
        builder: (context, _) {
          final s = d.store.value;
          final docked = s.panelPosition == 'left' || s.panelPosition == 'right';
          final oled = s.theme == 'oled';
          final accent = currentAccentHex(s);
          return SettingsGroups([
            SettingsGroup(title: 'Layout', width: 460, rows: [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: LayoutPicker(
                  value: s.layout,
                  enabled: !docked,
                  onChanged: (v) => d.store.update((x) => x.copyWith(layout: v)),
                ),
              ),
              SettingsRow(
                label: docked ? 'Docked left or right, the panel is a column' : 'Press L to cycle them',
                control: const Keycap('L'),
              ),
              SettingsRow(
                label: 'Density',
                control: SettingsSegmented<String>(
                  options: const [('compact', 'Compact'), ('comfortable', 'Comfortable'), ('spacious', 'Spacious')],
                  value: s.density,
                  onChanged: (v) => d.store.update((x) => x.copyWith(density: v)),
                ),
              ),
            ]),
            SettingsGroup(title: 'Look', rows: [
              SettingsRow(
                label: 'Theme',
                control: SettingsSegmented<String>(
                  options: const [('auto', 'Auto'), ('dark', 'Dark'), ('light', 'Light'), ('oled', 'OLED')],
                  value: s.theme,
                  onChanged: (v) => d.store.update((x) => x.copyWith(theme: v)),
                ),
              ),
              SettingsRow(
                label: 'Accent',
                control: AccentSwatches(
                  presets: accentPresets,
                  value: accent,
                  onChanged: (hex) {
                    setState(() => _badHex = false);
                    d.store.update((x) => x.copyWith(uiAccent: hex));
                  },
                ),
              ),
              SettingsRow(
                label: 'Custom accent',
                control: SettingsTextInput(
                  key: const ValueKey('accent-hex'),
                  value: accent,
                  width: 96,
                  mono: true,
                  error: _badHex ? 'Not a colour' : null,
                  onSubmitted: _customHex,
                ),
              ),
            ]),
            SettingsGroup(title: 'Panel', rows: [
              SettingsRow(
                label: 'Position',
                note: 'Moves when the panel next opens',
                control: SettingsSegmented<String>(
                  options: const [('bottom', 'Bottom'), ('top', 'Top'), ('left', 'Left'), ('right', 'Right')],
                  value: s.panelPosition,
                  onChanged: (v) => d.store.update((x) => x.copyWith(panelPosition: v)),
                ),
              ),
              SettingsRow(
                label: 'Translucent',
                note: oled ? 'Not with OLED' : 'Applies when Clippy next starts',
                control: SettingsToggle(
                  value: s.windowTransparent && !oled,
                  enabled: !oled,
                  onChanged: (v) => d.store.update((x) => x.copyWith(windowTransparent: v)),
                ),
              ),
            ]),
          ]);
        },
      );
}
