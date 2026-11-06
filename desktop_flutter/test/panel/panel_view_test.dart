import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/panel/cards/clip_card.dart';
import 'package:clippy_desktop/panel/cards/stage.dart';
import 'package:clippy_desktop/panel/panel_model.dart';
import 'package:clippy_desktop/panel/panel_view.dart';
import 'package:clippy_desktop/panel/strip_layout.dart';
import 'package:clippy_desktop/paste/paste_service.dart';
import 'package:clippy_desktop/ui/glyphs.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  late ClippyDb db;
  late PanelModel model;
  late ScrollController scroll;
  final pasted = <(int, PasteMode)>[];
  var at = 0;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-view-');
    db = ClippyDb.open('${tmp.path}/c.db');
    model = PanelModel(db: db);
    scroll = ScrollController();
    pasted.clear();
    at = 0;
  });
  tearDown(() {
    model.dispose();
    scroll.dispose();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  int add(String s, {ContentType type = ContentType.text}) =>
      db.insertClip(type: type, content: utf8.encode(s), mime: 'text/plain', preview: s, nowMs: ++at).id;

  Future<void> pump(WidgetTester t, {PanelCallbacks? on, double width = 1920}) async {
    t.view.physicalSize = Size(width, 380);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    model.refresh();
    await t.pumpWidget(MaterialApp(
      theme: clippyTheme(ClippyColors.oled()),
      home: Scaffold(
        body: PanelView(
          model: model,
          db: db,
          controller: scroll,
          panelChord: 'Ctrl+Alt+Shift+V',
          on: on ?? PanelCallbacks(paste: (id, mode) => pasted.add((id, mode)), hide: () {}),
        ),
      ),
    ));
  }

  testWidgets('the placeholder carries the count (Call 20, P02-10)', (t) async {
    await pump(t);
    expect(find.text('Search clips…'), findsOneWidget); // S8: no count while there's nothing
    add('a');
    add('b');
    add('https://c.dev', type: ContentType.link);
    await pump(t);
    expect(find.text('Search 3 clips…'), findsOneWidget);
    model.setTab(PanelTab.favourites);
    await t.pump();
    expect(find.text('Search favourites…'), findsOneWidget);
    model.setTab(PanelTab.all);
    model.setType(ContentType.link);
    await t.pump();
    expect(find.text('Search 1 link…'), findsOneWidget);
    model.setType(ContentType.text);
    await t.pump();
    expect(find.text('Search 2 text clips…'), findsOneWidget);
  });

  testWidgets('the token shows "type Link" with an x that removes it (P02-05)', (t) async {
    add('https://c.dev', type: ContentType.link);
    await pump(t);
    model.setType(ContentType.link);
    await t.pump();
    expect(find.text('type'), findsOneWidget);
    expect(find.text('Link'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('token-remove')));
    await t.pump();
    expect(model.typeToken, isNull);
  });

  testWidgets('tabs All and Favourites switch the list; the selected tab is underlined (P02-06)', (t) async {
    final a = add('a');
    add('b');
    db.toggleFavorite(a);
    await pump(t);
    expect(find.text('Codes'), findsNothing); // M4
    await t.tap(find.text('Favourites'));
    await t.pump();
    expect(model.tab, PanelTab.favourites);
    expect(model.clips.map((c) => c.id), [a]);
    expect(find.descendant(of: find.byKey(const ValueKey('tab-favourites')), matching: find.byKey(const ValueKey('tab-underline'))),
        findsOneWidget);
  });

  testWidgets('no incognito or settings button while their callbacks are null (P03-21)', (t) async {
    add('a');
    await pump(t);
    expect(find.byWidgetPredicate((w) => w is GlyphIcon && (w.glyph == Glyph.incog || w.glyph == Glyph.settings)),
        findsNothing);
    await pump(t, on: PanelCallbacks(paste: (_, _) {}, hide: () {}, incognito: () {}, settings: () {}));
    expect(find.byWidgetPredicate((w) => w is GlyphIcon && (w.glyph == Glyph.incog || w.glyph == Glyph.settings)),
        findsNWidgets(2));
  });

  testWidgets('pinned clips lead, followed by the hairline (P02-14)', (t) async {
    final p = add('pinned');
    add('plain 1');
    add('plain 2');
    db.togglePin(p);
    await pump(t);
    expect(model.clips.first.id, p);
    final hairline = t.getRect(find.byKey(const ValueKey('pinned-hairline')));
    final stage = t.getRect(find.byType(Stage));
    expect(hairline.left, greaterThan(stage.right));
    expect(hairline.right, lessThan(t.getRect(find.byType(ClipCard).first).left));
  });

  testWidgets("a click selects and doesn't paste; the stage's Paste button pastes (P04-02)", (t) async {
    add('a');
    final b = add('b'); // b is first (newest), so it's the stage
    final a = model.db.queryClips(const ClipQuery()).last.id;
    await pump(t);
    expect(model.selectedId, b);
    await t.tap(find.byType(ClipCard).first);
    await t.pump();
    expect(model.selectedId, a);
    expect(pasted, isEmpty);
    await t.tap(find.text('Paste'));
    expect(pasted, [(a, PasteMode.normal)]);
  });

  testWidgets('the vertical wheel scrolls the strip sideways at 2× the delta (P03-31)', (t) async {
    for (var i = 0; i < 30; i++) {
      add('clip $i');
    }
    await pump(t);
    final center = t.getCenter(find.byType(ClipCard).first);
    t.binding.handlePointerEvent(PointerScrollEvent(position: center, scrollDelta: const Offset(0, 100)));
    await t.pump();
    expect(scroll.offset, 200);
  });

  testWidgets('selecting past the right edge scrolls the minimum distance (P03-10, P02-21)', (t) async {
    for (var i = 0; i < 30; i++) {
      add('clip $i');
    }
    await pump(t);
    final target = model.clips[12].id;
    model.select(target);
    await t.pump();
    await t.pump();
    final layout = StripLayout.compute(model.clips, stageIndex: 12, panelWidth: 1920);
    expect(scroll.offset, layout.reveal(12, viewport: 1920, offset: 0));
    expect(t.getRect(find.byType(Stage)).right, lessThanOrEqualTo(1920));
  });

  testWidgets('the footer shows "Actions Ctrl K · Shortcuts ?" while the stage shows (X§3.4, P14-09)', (t) async {
    add('a');
    await pump(t);
    expect(find.text('Actions'), findsOneWidget);
    expect(find.text('Ctrl K'), findsOneWidget);
    expect(find.text('Shortcuts'), findsOneWidget);
    expect(find.text('?'), findsOneWidget);
  });

  test('footer actions per type when no stage shows (X§3.4)', () {
    expect(footerActionsFor(ContentType.link).map((a) => '${a.label} ${a.keys}'), ['Paste ↵', 'Open link Ctrl O', 'Actions Ctrl K']);
    expect(footerActionsFor(ContentType.text).map((a) => '${a.label} ${a.keys}'), ['Paste ↵', 'Edit Ctrl E', 'Actions Ctrl K']);
    expect(footerActionsFor(ContentType.image).map((a) => '${a.label} ${a.keys}'), ['Paste ↵', 'Open Ctrl O', 'Actions Ctrl K']);
  });

  testWidgets('right-click opens the context menu overlay for that clip', (t) async {
    final a = add('a');
    add('b');
    await pump(t);
    await t.tap(find.byType(ClipCard).first, buttons: kSecondaryButton);
    await t.pump();
    expect(model.overlay, isA<ContextMenu>());
    expect((model.overlay! as ContextMenu).clipId, a);
  });

  testWidgets('the strip lists 500 clips and builds only the visible ones', (t) async {
    for (var i = 0; i < 520; i++) {
      add('clip $i');
    }
    await pump(t);
    expect(model.clips, hasLength(500));
    expect(find.byType(ClipCard, skipOffstage: false).evaluate().length, lessThan(16));
  });

  testWidgets('typing in the search field searches (PX-18)', (t) async {
    add('react notes');
    add('vue');
    await pump(t);
    await t.enterText(find.byType(EditableText), 'reac');
    await t.pump();
    expect(model.query, 'reac');
    expect(model.clips.map((c) => c.preview), ['react notes']);
  });

  testWidgets('the scroll thumb shows only when the strip overflows (X§2.5)', (t) async {
    add('one');
    await pump(t);
    expect(find.byKey(const ValueKey('scroll-thumb')), findsNothing);
    for (var i = 0; i < 20; i++) {
      add('clip $i');
    }
    model.refresh();
    await t.pump();
    await t.pump();
    expect(find.byKey(const ValueKey('scroll-thumb')), findsOneWidget);
  });
}
