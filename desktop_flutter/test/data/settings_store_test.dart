import 'dart:io';

import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/data/settings.dart';
import 'package:clippy_desktop/data/settings_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  late ClippyDb db;
  late Map<String, String> base; // what opening wrote (migration markers)
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-store-');
    db = ClippyDb.open('${tmp.path}/c.db');
    base = db.settingsRows();
  });
  tearDown(() {
    db.close();
    tmp.deleteSync(recursive: true);
  });

  test('changing the theme writes the theme only (PX-24)', () async {
    final store = SettingsStore(db);
    await store.update((s) => s.copyWith(theme: 'dark'));
    expect(db.settingsRows(), {...base, 'theme': 'dark'});
    expect(store.value.theme, 'dark');
  });

  test("rows it doesn't change stay, Electron's own keys included (Review Focus 3)", () async {
    db.setSetting('history_size', '2000');
    db.setSetting('electron_only_key', 'x');
    final store = SettingsStore(db);
    await store.update((s) => s.copyWith(density: 'compact'));
    expect(db.settingsRows(), {...base, 'history_size': '2000', 'electron_only_key': 'x', 'density': 'compact'});
  });

  test('a tip step the model advanced after start-up is kept (plan 2a deferred minor)', () async {
    final store = SettingsStore(db);
    db.setSetting('ui_tip_step', '2'); // the model moved on
    await store.update((s) => s.copyWith(theme: 'light'));
    expect(db.settingsRows()['ui_tip_step'], '2');
    expect(store.value.uiTipStep, 2);
  });

  test('listeners and onApplied hear the old and new values', () async {
    final store = SettingsStore(db);
    Settings? old, now;
    var notified = 0;
    store.addListener(() => notified++);
    store.onApplied = (o, n) => (old, now) = (o, n);
    await store.update((s) => s.copyWith(panelPosition: 'right'));
    expect((old?.panelPosition, now?.panelPosition, notified), ('bottom', 'right', 1));
  });

  test('an update that changes nothing writes nothing and tells no one', () async {
    final store = SettingsStore(db);
    var notified = 0;
    store.addListener(() => notified++);
    await store.update((s) => s);
    expect(db.settingsRows(), base);
    expect(notified, 0);
  });
}
