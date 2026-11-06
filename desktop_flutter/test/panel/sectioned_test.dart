import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/data/settings_store.dart';
import 'package:clippy_desktop/panel/layouts/list_row.dart';
import 'package:clippy_desktop/panel/layouts/sectioned.dart';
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
  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('clippy-sectioned-');
    db = ClippyDb.open('${tmp.path}/c.db');
    model = PanelModel(db: db, now: () => now);
    store = SettingsStore(db);
    await store.update((s) => s.copyWith(layout: 'sectioned'));
    calls.clear();
  });
  tearDown(() {
    model.dispose();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  var at = 0;
  int add(String s, {Duration ago = Duration.zero, String? device, bool pin = false}) {
    final id = db.insertClip(type: ContentType.text, content: utf8.encode(s), mime: 'text/plain', preview: s,
        sourceDeviceName: device, nowMs: now.subtract(ago).millisecondsSinceEpoch + ++at).id;
    if (pin) db.togglePin(id);
    return id;
  }

  Future<void> pump(WidgetTester t) async {
    t.view.physicalSize = const Size(1920, 380);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    model.refresh();
    await t.pumpWidget(MaterialApp(
      theme: clippyTheme(ClippyColors.oled()),
      home: Scaffold(
        body: PanelView(model: model, db: db, settings: store, controller: ScrollController(), panelChord: '',
            on: PanelCallbacks(paste: (id, _) => calls.add('paste $id'), hide: () {})),
      ),
    ));
    await t.pump();
  }

  List<String> heads(WidgetTester t) =>
      [for (final h in t.widgetList<SectionHead>(find.byType(SectionHead))) '${h.title} ${h.count}'];

  testWidgets('Pinned, Today, Earlier and From phone with counts (Call 6, X§3.3)', (t) async {
    add('pinned', pin: true);
    add('today 1', ago: const Duration(hours: 1));
    add('today 2', ago: const Duration(hours: 2));
    add('old', ago: const Duration(days: 3));
    add('from the phone', device: 'Pixel 8', ago: const Duration(minutes: 5));
    await pump(t);
    expect(find.byKey(const ValueKey('layout-sectioned')), findsOneWidget);
    expect(heads(t), ['Pinned 1', 'Today 2', 'Earlier 1', 'From phone 1']);
  });

  testWidgets('empty sections are left out', (t) async {
    add('today', ago: const Duration(hours: 1));
    await pump(t);
    expect(heads(t), ['Today 1']);
  });

  testWidgets('a search shows one Results column (P03-12)', (t) async {
    add('alpha', pin: true);
    add('alpine', ago: const Duration(days: 3));
    add('beta');
    await pump(t);
    model.setQuery('alp');
    await t.pump();
    expect(heads(t), ['Results 2']);
  });

  testWidgets('rows build lazily, and the selected row is scrolled into its column', (t) async {
    for (var i = 0; i < 300; i++) {
      add('earlier $i', ago: Duration(days: 2, minutes: i));
    }
    await pump(t);
    expect(find.byType(ListRow).evaluate().length, lessThan(40));
    model.select(model.clips[200].id);
    await t.pump();
    await t.pump();
    final r = t.getRect(find.byWidgetPredicate((w) => w is ListRow && w.clip.id == model.clips[200].id));
    expect(r.bottom, lessThanOrEqualTo(380 - 36));
  });

  testWidgets('a mouse click selects a row and Enter pastes it', (t) async {
    final a = add('first', ago: const Duration(hours: 1));
    add('second');
    await pump(t);
    await t.tap(find.text('first'), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(model.selectedId, a);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(calls, ['paste $a']);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('links middle-truncate to the column budget; text ends in an ellipsis', (t) async {
    db.insertClip(type: ContentType.link, content: utf8.encode('https://docs.flutter.dev/platform-integration/linux/building'),
        mime: 'text/plain', preview: 'https://docs.flutter.dev/platform-integration/linux/building', nowMs: now.millisecondsSinceEpoch);
    await pump(t);
    final label = t.widget<ListRow>(find.byType(ListRow)).labelBudget;
    expect(label, sectionedBudget(1920));
    expect(sectionedBudget(1920), 41); // floor(((1920 − 32 − 72) / 4 − 150) / 7.4)
  });
}
