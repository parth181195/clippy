import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/data/settings_store.dart';
import 'package:clippy_desktop/panel/cards/clip_card.dart';
import 'package:clippy_desktop/panel/layouts/layout.dart';
import 'package:clippy_desktop/panel/layouts/mosaic_layout.dart';
import 'package:clippy_desktop/panel/panel_model.dart';
import 'package:clippy_desktop/panel/panel_view.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

ClipSummary c(int id, ContentType type, {String preview = 'x', bool pinned = false, int? tw, int? th}) => ClipSummary(
    id: id, type: type, preview: preview, sourceApp: null, isFavorite: false, isPinned: pinned, createdAt: id,
    sourceDeviceName: null, hasThumbnail: tw != null, thumbWidth: tw, thumbHeight: th);

void main() {
  test("packs X's sample: pinned apart, tall and long span both rows, singles pair up densely (Call 8)", () {
    final clips = [
      c(1, ContentType.link, pinned: true),
      c(2, ContentType.code, pinned: true),
      c(3, ContentType.image, tw: 1080, th: 2400), // tall: spans 2
      c(4, ContentType.text, preview: 'x' * 168), // long text: spans 2
      c(5, ContentType.image, tw: 1280, th: 400),
      c(6, ContentType.link),
      c(7, ContentType.color, preview: '#E95678'),
      c(8, ContentType.emoji),
    ];
    final l = MosaicLayout.compute(clips);
    expect([for (final col in l.columns) col.divider ? '|' : col.items.join('+')], ['0+1', '|', '2', '3', '4+5', '6+7']);
    expect([for (final col in l.columns) col.width.round()], [300, 13, 130, 280, 291, 160]);
  });

  test('a single after a tall card fills the earlier hole (dense)', () {
    final clips = [c(1, ContentType.text), c(2, ContentType.image, tw: 100, th: 300), c(3, ContentType.text)];
    expect([for (final col in MosaicLayout.compute(clips).columns) col.items.join('+')], ['0+2', '1']);
  });

  late Directory tmp;
  late ClippyDb db;
  late PanelModel model;
  late SettingsStore store;
  final calls = <String>[];
  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('clippy-mosaic-');
    db = ClippyDb.open('${tmp.path}/c.db');
    model = PanelModel(db: db);
    store = SettingsStore(db);
    await store.update((s) => s.copyWith(layout: 'mosaic'));
    calls.clear();
  });
  tearDown(() {
    model.dispose();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  Future<ScrollController> pump(WidgetTester t, int n) async {
    for (var i = 0; i < n; i++) {
      db.insertClip(type: ContentType.text, content: utf8.encode('clip $i'), mime: 'text/plain', preview: 'clip $i', nowMs: i);
    }
    t.view.physicalSize = const Size(1920, 380);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    model.refresh();
    final scroll = ScrollController();
    await t.pumpWidget(MaterialApp(
      theme: clippyTheme(ClippyColors.oled()),
      home: Scaffold(
        body: PanelView(model: model, db: db, settings: store, controller: scroll, panelChord: '',
            on: PanelCallbacks(paste: (id, _) => calls.add('paste $id'), hide: () {})),
      ),
    ));
    await t.pump();
    return scroll;
  }

  testWidgets('the Mosaic body: small cards, a ring on the selected one, a 40 px band', (t) async {
    await pump(t, 6);
    expect(find.byKey(const ValueKey('layout-mosaic')), findsOneWidget);
    final cards = t.widgetList<ClipCard>(find.byType(ClipCard)).toList();
    expect(cards.first.height, 131);
    expect(cards.first.bandHeight, 40);
    expect(find.byKey(const ValueKey('chosen-ring')), findsOneWidget); // the selected one
  });

  testWidgets('a mouse click selects and Enter pastes it', (t) async {
    await pump(t, 4);
    final second = model.clips[1].id;
    await t.tap(find.byWidgetPredicate((w) => w is ClipCard && w.clip.id == second), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(model.selectedId, second);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(calls, ['paste $second']);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('selecting past the right edge scrolls its column into view', (t) async {
    final scroll = await pump(t, 40);
    model.select(model.clips[30].id);
    await t.pump();
    await t.pump();
    expect(scroll.offset, greaterThan(0));
    final r = t.getRect(find.byWidgetPredicate((w) => w is ClipCard && w.clip.id == model.clips[30].id));
    expect(r.right, lessThanOrEqualTo(1920));
  });

  test('density narrows and widens the columns', () {
    final clips = [c(1, ContentType.text), c(2, ContentType.text)];
    expect(MosaicLayout.compute(clips, density: Density.compact).columns.single.width, 264);
  });

  // Found by the B2 shot: a file's three-line name overflowed a small card.
  testWidgets('every type fits a small Mosaic card', (t) async {
    final kinds = [
      (ContentType.file, 'IMG_20261106_183616_with_a_long_name.jpg', 'image/jpeg'),
      (ContentType.link, 'https://vercel.com/blog/a/very/long/path/that/goes/on', 'text/plain'),
      (ContentType.code, 'a\nb\nc\nd\ne\nf', 'text/plain'),
      (ContentType.color, '#E95678', 'text/plain'),
      (ContentType.emoji, '🫠', 'text/plain'),
      (ContentType.text, 'short text', 'text/plain'),
    ];
    for (final (i, (type, s, mime)) in kinds.indexed) {
      db.insertClip(type: type, content: utf8.encode(s), mime: mime, preview: s, nowMs: 100 + i);
    }
    await pump(t, 0);
    expect(t.takeException(), isNull);
  });
}
