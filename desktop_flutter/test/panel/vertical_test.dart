import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/data/settings_store.dart';
import 'package:clippy_desktop/panel/layouts/list_row.dart';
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
  late SettingsStore store;
  final now = DateTime(2026, 11, 6, 18);
  final calls = <String>[];
  var at = 0;
  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('clippy-vertical-');
    db = ClippyDb.open('${tmp.path}/c.db');
    model = PanelModel(db: db, now: () => now);
    store = SettingsStore(db);
    // Docked left: Vertical whatever the layout setting (Call 9).
    await store.update((s) => s.copyWith(panelPosition: 'left', layout: 'mosaic', theme: 'oled'));
    calls.clear();
    at = 0;
  });
  tearDown(() {
    model.dispose();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  int add(String s, {ContentType type = ContentType.text, String? app, bool pin = false}) {
    final id = db
        .insertClip(type: type, content: utf8.encode(s), mime: 'text/plain', preview: s, sourceApp: app,
            nowMs: now.subtract(const Duration(hours: 1)).millisecondsSinceEpoch - ++at)
        .id;
    if (pin) db.togglePin(id);
    return id;
  }

  Future<void> pump(WidgetTester t) async {
    t.view.physicalSize = const Size(420, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    model.refresh();
    await t.pumpWidget(MaterialApp(
      theme: clippyTheme(ClippyColors.oled()),
      home: Scaffold(
        body: PanelView(model: model, db: db, settings: store, controller: ScrollController(), panelChord: '',
            on: PanelCallbacks(paste: (id, _) => calls.add('paste $id'), hide: () {}, settings: () {}, incognito: () {})),
      ),
    ));
    await t.pump();
  }

  testWidgets("the header's two 44 h rows and the 64 h two-line footer (X§3.12)", (t) async {
    add('a');
    await pump(t);
    expect(find.byKey(const ValueKey('layout-vertical')), findsOneWidget);
    expect(t.getSize(find.byKey(const ValueKey('header-search-row'))).height, 44);
    expect(t.getSize(find.byKey(const ValueKey('header-tabs-row'))).height, 44);
    final search = t.getRect(find.byKey(const ValueKey('header-search-row')));
    final tabs = t.getRect(find.byKey(const ValueKey('header-tabs-row')));
    expect(tabs.top, search.bottom);
    expect(t.getSize(find.byKey(const ValueKey('footer'))), const Size(420, 64));
    expect(t.takeException(), isNull);
  });

  testWidgets('labels middle-truncate to 40 characters, text too, without a source column', (t) async {
    const long = 'Flutter desktop on GTK · Dart isolates for the clipboard watcher and boxes for every clip';
    add('newest'); // selected, so the long row shows no capsule
    add(long, app: 'com.slack.Slack');
    await pump(t);
    final row = t.widget<ListRow>(find.widgetWithText(ListRow, middleTruncate(long, 40)));
    expect((row.labelBudget, row.middleText, row.showSource), (40, true, false));
    expect(find.text(middleTruncate(long, 40)), findsOneWidget);
    expect(find.byKey(const ValueKey('app-tile')), findsNothing);
  });

  testWidgets('the selected row inverts and opens its capsule: source, type and size', (t) async {
    add('older');
    final link = add('https://github.com/parth181195/clippy', type: ContentType.link, app: 'com.mitchellh.ghostty');
    await pump(t);
    model.select(link);
    await t.pump();
    expect(find.text('Ghostty · Link · 37 characters'), findsOneWidget);
    final selected = find.byWidgetPredicate((w) => w is ListRow && w.selected);
    expect(t.getSize(selected).height, 36 + 26);
  });

  testWidgets('a hairline after the pinned rows', (t) async {
    add('pinned', pin: true);
    add('rest');
    await pump(t);
    expect(find.byKey(const ValueKey('pinned-hairline')), findsOneWidget);
    final hair = t.getRect(find.byKey(const ValueKey('pinned-hairline')));
    final rest = t.getRect(find.widgetWithText(ListRow, 'rest'));
    expect(hair.bottom, lessThanOrEqualTo(rest.top));
    expect(hair.top, greaterThanOrEqualTo(t.getRect(find.widgetWithText(ListRow, 'pinned')).bottom));
  });

  testWidgets('500 rows build lazily, and the selected one is scrolled into view', (t) async {
    for (var i = 0; i < 500; i++) {
      add('row $i', pin: i < 2);
    }
    await pump(t);
    expect(find.byType(ListRow).evaluate().length, lessThan(40));
    model.select(model.clips[400].id);
    await t.pump();
    await t.pump();
    final r = t.getRect(find.byWidgetPredicate((w) => w is ListRow && w.clip.id == model.clips[400].id));
    expect(r.top, greaterThanOrEqualTo(98));
    expect(r.bottom, lessThanOrEqualTo(1000 - 64));
    model.select(model.clips[0].id);
    await t.pump();
    await t.pump();
    expect(t.getRect(find.byWidgetPredicate((w) => w is ListRow && w.clip.id == model.clips[0].id)).top,
        greaterThanOrEqualTo(98));
  });

  testWidgets('↓ moves down the column, a click selects, Enter pastes', (t) async {
    final a = add('first'), b = add('second');
    await pump(t);
    expect(model.selectedId, a);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    expect(model.selectedId, b);
    await t.tap(find.text('first'), kind: PointerDeviceKind.mouse);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(calls, ['paste $a']);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
}
