import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/data/settings.dart';
import 'package:clippy_desktop/data/settings_store.dart';
import 'package:clippy_desktop/panel/layouts/layout.dart';
import 'package:clippy_desktop/panel/panel_model.dart';
import 'package:clippy_desktop/panel/panel_view.dart';
import 'package:clippy_desktop/panel/strip_layout.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('layoutFor: the chosen layout, or the column when docked left or right (Call 9, P03-09)', () {
    for (final (layout, want) in [
      ('cards', PanelLayout.cards),
      ('mosaic', PanelLayout.mosaic),
      ('sectioned', PanelLayout.sectioned),
      ('spotlight', PanelLayout.spotlight),
      ('junk', PanelLayout.cards),
    ]) {
      expect(layoutFor(Settings(layout: layout)), want, reason: layout);
      expect(layoutFor(Settings(layout: layout, panelPosition: 'top')), want);
      expect(layoutFor(Settings(layout: layout, panelPosition: 'left')), PanelLayout.vertical);
      expect(layoutFor(Settings(layout: layout, panelPosition: 'right')), PanelLayout.vertical);
    }
  });

  test('density scales card widths and list rows (Call 5, P03-15)', () {
    final c = ClipSummary(id: 1, type: ContentType.text, preview: '', sourceApp: null, isFavorite: false, isPinned: false,
        createdAt: 0, sourceDeviceName: null, hasThumbnail: false);
    expect([for (final d in Density.values) cardWidth(c, density: d)], [218, 248, 278]);
    expect([for (final d in Density.values) listRowHeight(d)], [28, 32, 40]);
    expect(densityFrom('junk'), Density.comfortable);
  });

  late Directory tmp;
  late ClippyDb db;
  late PanelModel model;
  late SettingsStore store;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-layouts-');
    db = ClippyDb.open('${tmp.path}/c.db');
    model = PanelModel(db: db);
    store = SettingsStore(db);
  });
  tearDown(() {
    model.dispose();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  Future<void> pump(WidgetTester t, {Size size = const Size(1920, 380)}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    model.refresh();
    await t.pumpWidget(MaterialApp(
      theme: clippyTheme(ClippyColors.oled()),
      home: Scaffold(
        body: PanelView(model: model, db: db, settings: store, controller: ScrollController(), panelChord: '',
            on: PanelCallbacks(paste: (_, _) {}, hide: () {})),
      ),
    ));
  }

  testWidgets('docking right shows the column and bottom brings the strip back; state survives (Review Focus 1)',
      (t) async {
    for (var i = 0; i < 4; i++) {
      db.insertClip(type: ContentType.text, content: utf8.encode('clip $i'), mime: 'text/plain', preview: 'clip $i', nowMs: i);
    }
    await pump(t);
    expect(find.byKey(const ValueKey('layout-cards')), findsOneWidget);
    model.setQuery('clip');
    model.select(model.clips[2].id);
    model.toggleChosen(model.clips[1].id);
    final sel = model.selectedId;
    await store.update((s) => s.copyWith(panelPosition: 'right'));
    await t.pump();
    expect(find.byKey(const ValueKey('layout-vertical')), findsOneWidget);
    await store.update((s) => s.copyWith(panelPosition: 'bottom'));
    await t.pump();
    expect(find.byKey(const ValueKey('layout-cards')), findsOneWidget);
    expect((model.query, model.selectedId, model.chosen.length), ('clip', sel, 1));
  });

  testWidgets('the theme applies at once: Light paints the Light background', (t) async {
    await pump(t);
    await store.update((s) => s.copyWith(theme: 'light'));
    await t.pump();
    expect(find.byWidgetPredicate((w) => w is ColoredBox && w.color == ClippyColors.light().bg), findsWidgets);
  });
}
