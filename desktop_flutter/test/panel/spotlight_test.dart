import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/data/settings_store.dart';
import 'package:clippy_desktop/panel/layouts/list_row.dart';
import 'package:clippy_desktop/panel/layouts/spotlight.dart';
import 'package:clippy_desktop/panel/panel_model.dart';
import 'package:clippy_desktop/panel/panel_view.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  late ClippyDb db;
  late PanelModel model;
  late SettingsStore store;
  final now = DateTime(2026, 11, 6, 18);
  final calls = <String>[];
  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('clippy-spotlight-');
    db = ClippyDb.open('${tmp.path}/c.db');
    model = PanelModel(db: db, now: () => now);
    store = SettingsStore(db);
    await store.update((s) => s.copyWith(layout: 'spotlight', theme: 'oled'));
    calls.clear();
  });
  tearDown(() {
    model.dispose();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  var at = 0;
  int add(String s, {ContentType type = ContentType.text, String? app}) => db
      .insertClip(type: type, content: utf8.encode(s), mime: 'text/plain', preview: s, sourceApp: app,
          nowMs: now.subtract(const Duration(minutes: 13)).millisecondsSinceEpoch - ++at)
      .id;

  Future<void> pump(WidgetTester t) async {
    t.view.physicalSize = const Size(1920, 380);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    model.refresh();
    await t.pumpWidget(MaterialApp(
      theme: clippyTheme(ClippyColors.oled()),
      home: Scaffold(
        body: PanelView(model: model, db: db, settings: store, controller: ScrollController(), panelChord: '',
            on: PanelCallbacks(paste: (id, _) => calls.add('paste $id'), hide: () {}, open: (id) => calls.add('open $id'))),
      ),
    ));
    await t.pump();
  }

  testWidgets('a 520 list, an inverted detail, and the info block without stored-only rows (Call 7, X§3.3)',
      (t) async {
    add('https://vercel.com/blog/building-an-interactive-3d-event-badge', type: ContentType.link, app: 'google-chrome');
    await pump(t);
    expect(find.byKey(const ValueKey('layout-spotlight')), findsOneWidget);
    expect(t.getSize(find.byKey(const ValueKey('spotlight-list'))).width, 520);
    final detail = t.widget<Container>(find.byKey(const ValueKey('spotlight-detail')));
    expect((detail.decoration! as BoxDecoration).color, ClippyColors.oled().stage);
    final info = t.widgetList<InfoRow>(find.byType(InfoRow)).map((r) => '${r.label}: ${r.value}').toList();
    expect(info, ['Source: Chrome', 'Type: Link · 62 characters', 'Copied: 13 min ago']);
    expect(find.textContaining('times'), findsNothing);
    expect(find.text('Phone'), findsNothing);
  });

  testWidgets('Paste and the secondary act on the selected clip', (t) async {
    final l = add('https://react.dev', type: ContentType.link);
    await pump(t);
    await t.tap(find.descendant(of: find.byKey(const ValueKey('spotlight-info')), matching: find.text('Paste')),
        kind: PointerDeviceKind.mouse);
    await t.tap(find.descendant(of: find.byKey(const ValueKey('spotlight-info')), matching: find.text('Open link')),
        kind: PointerDeviceKind.mouse);
    expect(calls, ['paste $l', 'open $l']);
  });

  testWidgets('clicking a row shows it in the detail; the selected row stays in view', (t) async {
    for (var i = 0; i < 60; i++) {
      add('row $i');
    }
    await pump(t);
    final target = model.clips[3];
    await t.tap(find.widgetWithText(ListRow, target.preview), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(model.selectedId, target.id);
    expect(find.descendant(of: find.byKey(const ValueKey('spotlight-detail')), matching: find.text(target.preview)),
        findsOneWidget);
    model.select(model.clips[50].id);
    await t.pump();
    await t.pump();
    final r = t.getRect(find.byWidgetPredicate((w) => w is ListRow && w.clip.id == model.clips[50].id));
    expect(r.bottom, lessThanOrEqualTo(380 - 36));
  });
}
