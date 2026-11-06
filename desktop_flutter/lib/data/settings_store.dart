import 'package:flutter/foundation.dart';

import 'clippy_db.dart';
import 'settings.dart';

/// The live settings (PX-24): what Settings shows and the app applies. A
/// save writes only the keys that changed, in one transaction, so rows other
/// code owns survive: Electron's own keys, and `ui_tip_step`, which the panel
/// advances after start-up (plan 2a deferred minor).
class SettingsStore extends ChangeNotifier {
  SettingsStore(this.db) : _value = Settings.fromRows(db.settingsRows());

  final ClippyDb db;
  Settings _value;

  /// Called after each save that changed something, with the values before
  /// and after: main re-applies shortcuts, theme and the rest.
  void Function(Settings old, Settings now)? onApplied;

  Settings get value => _value;

  Future<void> update(Settings Function(Settings) change) async {
    final old = _value;
    final next = change(old);
    final before = old.toRows(), after = next.toRows();
    final changed = {
      for (final e in after.entries)
        if (e.key != 'ui_tip_step' && before[e.key] != e.value) e.key: e.value,
    };
    if (changed.isEmpty) return;
    db.setSettings(changed);
    _value = Settings.fromRows(db.settingsRows());
    notifyListeners();
    onApplied?.call(old, _value);
  }
}
