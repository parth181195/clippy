import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/app/app_info.dart';
import 'package:clippy_desktop/app/update_check.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/data/settings_store.dart';
import 'package:clippy_desktop/panel/panel_model.dart';
import 'package:clippy_desktop/settings/about_section.dart';
import 'package:clippy_desktop/settings/controls.dart' show groupDigits;
import 'package:clippy_desktop/settings/sections.dart';
import 'package:clippy_desktop/ui/primitives.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  late ClippyDb db;
  late PanelModel model;
  late SettingsStore store;
  final opened = <String>[];
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-about-');
    db = ClippyDb.open('${tmp.path}/c.db');
    model = PanelModel(db: db, toastFor: const Duration(milliseconds: 10));
    store = SettingsStore(db);
    opened.clear();
  });
  tearDown(() {
    model.dispose();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  const info = AppInfo(
      version: '0.5.0',
      commit: 'a261cb7',
      runtime: 'Flutter 3.41 · Dart 3.11',
      shellExtension: '0.5.0',
      gnome: '50.1',
      platform: 'linux',
      dataDir: '~/.config/clippy/clippy',
      dbBytes: 3250585,
      historyCount: 1234,
      codesCount: 2,
      codesBackend: 'gnome_libsecret',
      phones: [(name: 'Pixel 8', appVersion: '0.4.0')]);

  String release(String tag) => jsonEncode({'tag_name': tag, 'html_url': 'https://x/$tag', 'assets': [{'name': 'a.deb'}]});

  Future<UpdateCheck> pump(WidgetTester t, {Size size = const Size(1600, 380), FutureOr<({int status, String body})> Function()? answer}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final u = UpdateCheck(db: db, current: '0.5.0', daily: () => false, env: const {}, get: (_) async => answer!());
    await t.pumpWidget(MaterialApp(
      theme: clippyTheme(ClippyColors.oled()),
      home: Scaffold(
          body: AboutSection(
              deps: SettingsDeps(
                  model: model, store: store, db: db, updates: u, appInfo: () async => info, openUrl: opened.add))),
    ));
    await t.pump();
    return u;
  }

  testWidgets("v0.4.2's rows: build, data, the phone app against the latest, links (P14-12)", (t) async {
    final u = await pump(t, answer: () => (status: 200, body: release('v0.6.0')));
    for (final s in ['Clippy 0.5.0', 'a261cb7', 'Flutter 3.41 · Dart 3.11', 'v0.5.0 · GNOME 50.1', 'linux',
        '${groupDigits(1234)} clips · 3.1 MB', '2 · keyring', '~/.config/clippy/clippy', '0.4.0', 'GPL-3.0', 'Not checked yet']) {
      expect(find.text(s), findsOneWidget, reason: s);
    }
    await u.check();
    await t.pump();
    expect(find.text('0.4.0 → 0.6.0 available'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('about-newer')), kind: PointerDeviceKind.mouse);
    await t.ensureVisible(find.text('Report a bug'));
    await t.tap(find.text('Report a bug'), kind: PointerDeviceKind.mouse);
    expect(opened, ['https://x/v0.6.0', 'https://github.com/parth181195/clippy/issues/new']);
  });

  testWidgets('the status line: checking, failed, up to date; Check now is off while checking; Check daily saves', (t) async {
    final gate = Completer<({int status, String body})>();
    await pump(t, answer: () => gate.future);
    await t.tap(find.byKey(const ValueKey('about-check')), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(find.text('Checking…'), findsOneWidget);
    expect(t.widget<TextBtn>(find.byKey(const ValueKey('about-check'))).onPressed, isNull);
    gate.complete((status: 403, body: ''));
    await t.pump();
    expect(find.text('Couldn’t check · GitHub answered 403'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('toggle-check-daily')), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(db.settingsRows()['auto_update_check'], 'true');
  });

  test('the status and phone texts', () {
    final now = DateTime(2026, 11, 7, 10);
    expect(updateStatus(null, now).text, 'Not checked yet');
    expect(phoneAppText(info, null), '0.4.0');
    expect(phoneAppText(const AppInfo(version: '', commit: null, runtime: '', shellExtension: null, gnome: null, platform: '',
        dataDir: '', dbBytes: 0, historyCount: 0, codesCount: 0, codesBackend: 'none', phones: []), null), 'not paired');
    expect(tildePath('/home/me/.config/clippy/clippy', '/home/me'), '~/.config/clippy/clippy');
    expect(runtimeText(flutter: '3.41.2', dart: '3.11.0 (stable)'), 'Flutter 3.41 · Dart 3.11');
  });

  testWidgets('no overflow in the strip or the 420 px column', (t) async {
    for (final s in [const Size(1280, 380), const Size(420, 900)]) {
      await pump(t, size: s, answer: () => (status: 200, body: release('v0.5.0')));
      await t.pump();
      expect(t.takeException(), isNull, reason: '$s');
    }
  });
}
