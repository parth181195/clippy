import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/app/incognito.dart';
import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/data/settings_store.dart';
import 'package:clippy_desktop/panel/cards/clip_card.dart';
import 'package:clippy_desktop/panel/cards/stage.dart';
import 'package:clippy_desktop/panel/incognito_banner.dart';
import 'package:clippy_desktop/panel/panel_model.dart';
import 'package:clippy_desktop/panel/panel_view.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  late ClippyDb db;
  late PanelModel model;
  late Incognito incognito;
  var elapsed = Duration.zero;
  final start = DateTime(2026, 11, 7, 10);
  final linux = TargetPlatformVariant.only(TargetPlatform.linux);
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-incognito-');
    db = ClippyDb.open('${tmp.path}/c.db');
    model = PanelModel(db: db);
    elapsed = Duration.zero;
    incognito = Incognito(autoOff: () => const Duration(minutes: 5), now: () => start.add(elapsed));
    for (var i = 0; i < 3; i++) {
      db.insertClip(type: ContentType.text, content: utf8.encode('c$i'), mime: 'text/plain', preview: 'c$i', nowMs: i);
    }
  });
  tearDown(() {
    incognito.resume();
    model.dispose();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  Future<void> pump(WidgetTester t, {SettingsStore? store}) async {
    t.view.physicalSize = const Size(1920, 380);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    model.refresh();
    await t.pumpWidget(MaterialApp(
      theme: clippyTheme(ClippyColors.oled()),
      home: Scaffold(
        body: PanelView(model: model, db: db, controller: ScrollController(), panelChord: '', incognito: incognito,
            settings: store,
            on: PanelCallbacks(paste: (_, _) {}, hide: () {}, incognito: incognito.toggle)),
      ),
    ));
    await t.pump();
  }

  testWidgets('on: the pill, the banner with its countdown, 232 cards, the paused caption (X§3.6, P06-02)', (t) async {
    await pump(t);
    expect(find.byType(IncognitoBanner), findsNothing);
    expect(t.widget<ClipCard>(find.byType(ClipCard).first).height, cardHeight);
    incognito.toggle();
    await t.pump();
    expect(find.byKey(const ValueKey('incognito-pill')), findsOneWidget);
    expect(find.text('Clippy isn’t saving or syncing new copies.'), findsOneWidget);
    expect(find.text('Resumes in 5:00'), findsOneWidget);
    expect(t.getSize(find.byType(IncognitoBanner)).height, 40);
    expect(t.widget<ClipCard>(find.byType(ClipCard).first).height, 232);
    expect(t.widget<Stage>(find.byType(Stage)).height, 232);
    expect(find.text('Capture paused'), findsOneWidget);
    elapsed = const Duration(seconds: 48);
    await t.pump(const Duration(seconds: 48));
    expect(find.text('Resumes in 4:12'), findsOneWidget);
    expect(t.takeException(), isNull);
    incognito.resume(); // no timer left pending
  });

  testWidgets('Resume capture, the pill, and Ctrl+Shift+I turn it off and on', (t) async {
    await pump(t);
    incognito.toggle();
    await t.pump();
    await t.tap(find.text('Resume capture'), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(incognito.on, false);
    expect(find.byType(IncognitoBanner), findsNothing);
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyI);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
    expect(incognito.on, true);
    await t.tap(find.byKey(const ValueKey('incognito-pill')), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(incognito.on, false);
  }, variant: linux);

  testWidgets('turned on while hidden (D-Bus), the banner is there at the next show', (t) async {
    incognito.toggle();
    await pump(t);
    expect(find.byType(IncognitoBanner), findsOneWidget);
    incognito.resume();
  });

  testWidgets('every layout fits under the banner', (t) async {
    final store = SettingsStore(db);
    for (final layout in ['mosaic', 'sectioned', 'spotlight']) {
      await t.runAsync(() => store.update((s) => s.copyWith(layout: layout, theme: 'oled')));
      incognito.toggle();
      await pump(t, store: store);
      expect(find.byKey(ValueKey('layout-$layout')), findsOneWidget);
      expect(t.takeException(), isNull, reason: layout);
      incognito.resume();
    }
  });
}
