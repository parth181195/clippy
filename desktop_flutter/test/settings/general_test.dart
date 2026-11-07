import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/data/settings_store.dart';
import 'package:clippy_desktop/panel/panel_model.dart';
import 'package:clippy_desktop/settings/general_section.dart';
import 'package:clippy_desktop/settings/sections.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  late ClippyDb db;
  late PanelModel model;
  late SettingsStore store;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-general-');
    db = ClippyDb.open('${tmp.path}/c.db');
    model = PanelModel(db: db, toastFor: const Duration(milliseconds: 10));
    store = SettingsStore(db);
  });
  tearDown(() {
    model.dispose();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  Future<void> pump(WidgetTester t) async {
    t.view.physicalSize = const Size(1600, 380);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: clippyTheme(ClippyColors.oled()),
      home: Scaffold(body: GeneralSection(deps: SettingsDeps(model: model, store: store, db: db))),
    ));
    await t.pump();
  }

  testWidgets('history size steps through v0.4.2 sizes and saves', (t) async {
    await pump(t);
    expect(find.text('500'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('step-up')), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(store.value.historySize, 1000);
    expect(SettingsStore(db).value.historySize, 1000);
    expect(find.text('1 000'), findsOneWidget);
  });

  testWidgets('Clear history asks first, keeps pinned and favourites, then toasts and re-lists (P02-19)', (t) async {
    for (var i = 0; i < 5; i++) {
      db.insertClip(type: ContentType.text, content: utf8.encode('c$i'), mime: 'text/plain', preview: 'c$i', nowMs: i);
    }
    final all = db.queryClips(const ClipQuery());
    db.togglePin(all[0].id);
    db.toggleFavorite(all[1].id);
    model.refresh();
    await pump(t);
    await t.tap(find.text('Clear…'), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(find.text('Clear 3 clips? Pinned and favourites stay.'), findsOneWidget);
    await t.tap(find.text('Cancel'), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(db.queryClips(const ClipQuery()), hasLength(5));
    await t.tap(find.text('Clear…'), kind: PointerDeviceKind.mouse);
    await t.pump();
    await t.tap(find.text('Clear'), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(db.queryClips(const ClipQuery()), hasLength(2));
    expect(model.clips, hasLength(2));
    expect(model.toast?.text, 'Cleared 3 clips');
    expect(find.text('Clear…'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 50));
  });

  testWidgets('with nothing to clear the button is off', (t) async {
    await pump(t);
    await t.tap(find.text('Clear…'), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(find.text('Cancel'), findsNothing);
  });

  testWidgets('sound and notifications on copy save (P10-04)', (t) async {
    await pump(t);
    await t.tap(find.byKey(const ValueKey('toggle-sound')), kind: PointerDeviceKind.mouse);
    await t.tap(find.byKey(const ValueKey('toggle-notifications')), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect((store.value.soundOnCopy, store.value.notificationsOnCopy), (false, true));
  });

  testWidgets('launch at login and crash reports show, and save (P14-01, P14-06)', (t) async {
    await pump(t);
    expect(find.text('Launch at login'), findsOneWidget);
    expect(find.text('Crash reports'), findsOneWidget);
    for (final k in ['toggle-autostart', 'toggle-crash-reports']) {
      await t.ensureVisible(find.byKey(ValueKey(k)));
      await t.pump();
      await t.tap(find.byKey(ValueKey(k)), kind: PointerDeviceKind.mouse);
      await t.pump();
    }
    expect((store.value.autostart, store.value.errorReporting), (false, false));
    expect((db.settingsRows()['autostart'], db.settingsRows()['error_reporting']), ('false', 'false'));
  });
}
