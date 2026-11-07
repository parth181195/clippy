import 'package:flutter/material.dart';

import '../data/settings.dart';
import 'controls.dart';
import 'sections.dart';
import 'settings_view.dart';

/// Settings' chords by v0.4.2's action names, as GnomeShortcuts takes them.
Map<String, String> shortcutChords(Settings s) => {
      'toggle': s.hotkeyPanel,
      'paste-last': s.hotkeyPasteLast,
      'toggle-incognito': s.hotkeyIncognito,
      'pick-color': s.hotkeyPickColor,
      'codes': s.hotkeyCodes,
      'screenshot': s.hotkeyScreenshot,
    };

/// GnomeShortcuts.findConflict's owner as a sentence (plan 2b Call 11).
String conflictNote(String owner) {
  final custom = RegExp(r'^Custom shortcut (“.*”)$').firstMatch(owner);
  if (custom != null) return 'Already used by your shortcut ${custom[1]} in GNOME';
  final i = owner.indexOf(': ');
  if (i < 0) return 'Already used by $owner in GNOME';
  return 'Already used by “${owner.substring(i + 2)}” in ${owner.substring(0, i)}';
}

typedef _Row = ({String action, String label, bool optional});

/// The five v0.4.2 chords (Call 11), then taking a screenshot (M6).
const List<_Row> _rows = [
  (action: 'toggle', label: 'Open Clippy', optional: false),
  (action: 'paste-last', label: 'Paste the last clip', optional: false),
  (action: 'toggle-incognito', label: 'Turn incognito on or off', optional: false),
  (action: 'pick-color', label: 'Pick a colour from the screen', optional: true),
  (action: 'codes', label: 'Open two-factor codes', optional: true),
  (action: 'screenshot', label: 'Take a screenshot', optional: true),
];

Settings _with(Settings s, String action, String chord) => switch (action) {
      'toggle' => s.copyWith(hotkeyPanel: chord),
      'paste-last' => s.copyWith(hotkeyPasteLast: chord),
      'toggle-incognito' => s.copyWith(hotkeyIncognito: chord),
      'pick-color' => s.copyWith(hotkeyPickColor: chord),
      'screenshot' => s.copyWith(hotkeyScreenshot: chord),
      _ => s.copyWith(hotkeyCodes: chord),
    };

/// Settings → Shortcuts (PX-05–PX-08): each chord with Change, Clear for the
/// optional ones, and a warning when another Clippy chord or a GNOME
/// binding already has it.
class ShortcutsSection extends StatefulWidget {
  const ShortcutsSection({super.key, required this.deps});
  final SettingsDeps deps;

  @override
  State<ShortcutsSection> createState() => _ShortcutsSectionState();
}

class _ShortcutsSectionState extends State<ShortcutsSection> {
  Map<String, String?> _conflicts = const {};
  Map<String, String> _asked = const {};
  String? _capturing;

  SettingsDeps get d => widget.deps;

  @override
  void initState() {
    super.initState();
    d.store.addListener(_lookUp);
    _lookUp();
  }

  @override
  void dispose() {
    d.store.removeListener(_lookUp);
    super.dispose();
  }

  /// Asks GNOME who else holds each chord, again whenever one changes.
  Future<void> _lookUp() async {
    final gnome = d.gnome;
    final chords = shortcutChords(d.store.value);
    if (gnome == null || _same(chords, _asked)) return;
    _asked = chords;
    final found = <String, String?>{};
    for (final MapEntry(:key, :value) in chords.entries) {
      found[key] = await gnome.findConflict(value);
    }
    if (mounted && _same(chords, _asked)) setState(() => _conflicts = found);
  }

  static bool _same(Map<String, String> a, Map<String, String> b) =>
      a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

  Widget _row(Settings s, Map<String, String> chords, _Row r) {
    final chord = chords[r.action] ?? '';
    final dupe = chord.isNotEmpty && chords.entries.any((e) => e.key != r.action && e.value == chord);
    final conflict = _conflicts[r.action];
    final capturing = _capturing == r.action;
    final note = capturing
        ? 'Press the new shortcut. Esc cancels.'
        : dupe
            ? 'Also used by another Clippy shortcut'
            : conflict != null && chord.isNotEmpty
                ? conflictNote(conflict)
                : null;
    return SettingsRow(
      label: r.label,
      note: note,
      warn: !capturing && note != null,
      control: ShortcutField(
        chord: chord,
        optional: r.optional,
        onCapturing: (on) => setState(() => _capturing = on ? r.action : null),
        onChanged: (v) => d.store.update((x) => _with(x, r.action, v)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: d.store,
        builder: (context, _) {
          final s = d.store.value;
          final chords = shortcutChords(s);
          return SettingsGroups([
            SettingsGroup(title: 'Clippy', width: 460, rows: [for (final r in _rows.take(3)) _row(s, chords, r)]),
            SettingsGroup(title: 'Optional', width: 460, rows: [for (final r in _rows.skip(3)) _row(s, chords, r)]),
          ]);
        },
      );
}
