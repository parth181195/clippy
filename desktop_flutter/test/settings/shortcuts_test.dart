import 'dart:io';

import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/data/settings_store.dart';
import 'package:clippy_desktop/panel/panel_model.dart';
import 'package:clippy_desktop/panel/panel_view.dart';
import 'package:clippy_desktop/settings/controls.dart';
import 'package:clippy_desktop/settings/shortcuts_section.dart';
import 'package:clippy_desktop/shell/gnome_shortcuts.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  late ClippyDb db;
  late PanelModel model;
  late SettingsStore store;
  final linux = TargetPlatformVariant.only(TargetPlatform.linux);
  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('clippy-shortcuts-');
    db = ClippyDb.open('${tmp.path}/c.db');
    model = PanelModel(db: db);
    store = SettingsStore(db);
    await store.update((s) => s.copyWith(theme: 'oled', uiSettingsSection: 'shortcuts', hotkeyCodes: 'Super+V'));
  });
  tearDown(() {
    model.dispose();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  // GNOME Shell holds Super+V.
  final gnome = GnomeShortcuts(run: (args) async => switch (args) {
        ['list-recursively', 'org.gnome.shell.keybindings'] =>
          "org.gnome.shell.keybindings toggle-message-tray ['<Super>v', '<Super>m']",
        ['get', _, 'custom-keybindings'] => '@as []',
        _ => throw Exception('no schema'),
      });

  Future<void> pump(WidgetTester t) async {
    t.view.physicalSize = const Size(1920, 380);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    model.openSettings();
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PanelView(model: model, db: db, settings: store, controller: ScrollController(), panelChord: '',
            gnome: gnome, on: PanelCallbacks(paste: (_, _) {}, hide: () {}, settings: model.toggleSettings)),
      ),
    ));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pump();
  }

  Finder field(String label) =>
      find.descendant(of: find.widgetWithText(Row, label).first, matching: find.byType(ShortcutField));
  Finder inField(String label, String text) => find.descendant(of: field(label), matching: find.text(text));

  testWidgets("v0.4.2's five chords and M6's screenshot, with Clear only on the optional ones (PX-05, PX-07)", (t) async {
    await pump(t);
    expect([for (final f in t.widgetList<ShortcutField>(find.byType(ShortcutField))) f.chord],
        ['Ctrl+Alt+Shift+V', 'Ctrl+Alt+V', 'Ctrl+Shift+I', '', 'Super+V', '']);
    expect([for (final f in t.widgetList<ShortcutField>(find.byType(ShortcutField))) f.optional],
        [false, false, false, true, true, true]);
    expect(find.text('Take a screenshot'), findsOneWidget);
  });

  testWidgets('a captured chord saves; Esc cancels the capture without leaving Settings', (t) async {
    await pump(t);
    await t.tap(inField('Paste the last clip', 'Change'), kind: PointerDeviceKind.mouse);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    expect(find.byKey(const ValueKey('settings-view')), findsOneWidget);
    expect(find.text('Press keys…'), findsNothing);
    await t.tap(inField('Paste the last clip', 'Change'), kind: PointerDeviceKind.mouse);
    await t.pump();
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyB);
    await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
    expect(store.value.hotkeyPasteLast, 'Ctrl+Alt+B');
  }, variant: linux);

  testWidgets('Shift and a letter is refused with a hint; then Ctrl makes it a chord (plan 7 Call 10)', (t) async {
    await pump(t);
    await t.tap(inField('Paste the last clip', 'Change'), kind: PointerDeviceKind.mouse);
    await t.pump();
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyA);
    await t.pump();
    expect(find.text('Add Ctrl, Alt or Super'), findsOneWidget);
    expect(store.value.hotkeyPasteLast, 'Ctrl+Alt+V');
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyA);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.pump();
    expect(store.value.hotkeyPasteLast, 'Ctrl+Shift+A');
  }, variant: linux);

  testWidgets('Clear unsets an optional chord (PX-07)', (t) async {
    await pump(t);
    await t.tap(inField('Open two-factor codes', 'Clear'), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(store.value.hotkeyCodes, '');
  }, variant: linux);

  testWidgets('a chord another Clippy shortcut has is flagged', (t) async {
    await store.update((s) => s.copyWith(hotkeyPickColor: 'Ctrl+Alt+V'));
    await pump(t);
    expect(find.text('Also used by another Clippy shortcut'), findsNWidgets(2));
  });

  testWidgets('a chord GNOME already has is flagged with its owner (PX-08)', (t) async {
    await pump(t);
    expect(find.text('Already used by “Toggle message tray” in GNOME Shell'), findsOneWidget);
  });

  test('conflict owners read as sentences', () {
    expect(conflictNote('GNOME Shell: Toggle message tray'), 'Already used by “Toggle message tray” in GNOME Shell');
    expect(conflictNote('Custom shortcut “Terminal”'), 'Already used by your shortcut “Terminal” in GNOME');
  });

  test("shortcutChords maps settings to v0.4.2's action names", () {
    expect(shortcutChords(store.value), {
      'toggle': 'Ctrl+Alt+Shift+V',
      'paste-last': 'Ctrl+Alt+V',
      'toggle-incognito': 'Ctrl+Shift+I',
      'pick-color': '',
      'codes': 'Super+V',
      'screenshot': '',
    });
    store.update((s) => s.copyWith(hotkeyScreenshot: 'Super+Shift+S'));
    expect(shortcutChords(store.value)['screenshot'], 'Super+Shift+S');
  });
}
