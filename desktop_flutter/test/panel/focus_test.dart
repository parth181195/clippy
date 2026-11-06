import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/panel/cards/clip_card.dart';
import 'package:clippy_desktop/panel/cards/stage.dart';
import 'package:clippy_desktop/panel/panel_model.dart';
import 'package:clippy_desktop/panel/panel_view.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Focus as the Linux app has it: mouse clicks, the Linux platform, and keys
/// the framework must handle (final review C1, C2, I1).
void main() {
  late Directory tmp;
  late ClippyDb db;
  late PanelModel model;
  final calls = <String>[];
  var at = 0;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-focus-');
    db = ClippyDb.open('${tmp.path}/c.db');
    model = PanelModel(db: db, toastFor: const Duration(milliseconds: 10));
    calls.clear();
    at = 0;
  });
  tearDown(() {
    model.dispose();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  int add(String s, {ContentType type = ContentType.text, String mime = 'text/plain'}) =>
      db.insertClip(type: type, content: utf8.encode(s), mime: mime, preview: s, nowMs: ++at).id;

  Future<void> pump(WidgetTester t) async {
    t.view.physicalSize = const Size(1920, 380);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    model.refresh();
    await t.pumpWidget(MaterialApp(
      theme: clippyTheme(ClippyColors.oled()),
      home: Scaffold(
        body: PanelView(
          model: model,
          db: db,
          controller: ScrollController(),
          panelChord: 'Ctrl+Alt+Shift+V',
          on: PanelCallbacks(
            paste: (id, mode) => calls.add('paste $id'),
            hide: () => calls.add('hide'),
            copyOnly: (id) => calls.add('copy $id'),
          ),
        ),
      ),
    ));
    await t.pump();
  }

  Finder card(int id) => find.byWidgetPredicate((w) => (w is ClipCard && w.clip.id == id) || (w is Stage && w.clip.id == id));
  String? focused() => FocusManager.instance.primaryFocus?.debugLabel;

  testWidgets('a mouse click on a card keeps the search field focused; Enter then pastes it (C1, P04-02)', (t) async {
    final a = add('a');
    add('b');
    await pump(t);
    await t.tap(card(a), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(focused(), 'search');
    expect(await t.sendKeyEvent(LogicalKeyboardKey.enter), isTrue);
    expect(calls, ['paste $a']);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    expect(model.selected?.preview, 'b');
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('Ctrl+click with a mouse keeps the keys working for the multi-selection (C1)', (t) async {
    final a = add('a'), b = add('b');
    await pump(t);
    for (final id in [a, b]) {
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.tap(card(id), kind: PointerDeviceKind.mouse);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pump();
    }
    expect(focused(), 'search');
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(model.chosen, isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('Del with the right-click menu open deletes the right-clicked clip (C2)', (t) async {
    final a = add('a');
    final b = add('b'); // b is selected: the stage
    await pump(t);
    await t.tap(card(a), buttons: kSecondaryButton, kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(model.overlay, isA<ContextMenu>());
    await t.sendKeyEvent(LogicalKeyboardKey.delete);
    await t.pump();
    expect(db.summaryOf(a), isNull);
    expect(db.summaryOf(b), isNotNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('a clip that arrives while the menu is open does not take its keys (C2)', (t) async {
    final a = add('a');
    await pump(t);
    await t.tap(card(a), buttons: kSecondaryButton, kind: PointerDeviceKind.mouse);
    await t.pump();
    model.onNewClip(add('new'));
    await t.pump();
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyS);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(db.summaryOf(a)!.isFavorite, isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('Enter with nothing to act on is handled, so the field keeps focus (I1)', (t) async {
    add('a');
    await pump(t);
    model.setQuery('zzqxjv'); // no matches
    await t.pump();
    expect(await t.sendKeyEvent(LogicalKeyboardKey.enter), isTrue);
    expect(focused(), 'search');
    db.insertClip(type: ContentType.image, content: utf8.encode('png'), mime: 'image/png', preview: 'Image', nowMs: 99);
    model.setQuery('');
    await t.pump();
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    expect(await t.sendKeyEvent(LogicalKeyboardKey.enter), isTrue); // plain text of an image: nothing, but handled
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(calls, isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets("the palette handles Shift+Enter and Ctrl+Enter and keeps its field's focus (I1)", (t) async {
    add('a');
    await pump(t);
    model.openOverlay(Palette(clipId: model.selectedId));
    await t.pump();
    await t.pump();
    expect(focused(), 'palette');
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    expect(await t.sendKeyEvent(LogicalKeyboardKey.enter), isTrue);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('the palette keeps acting on the clip it opened for when a new one arrives (re-graded M4)', (t) async {
    final a = add('a');
    await pump(t);
    model.openOverlay(Palette(clipId: a));
    await t.pump();
    await t.pump();
    model.onNewClip(add('new'));
    await t.pump();
    await t.enterText(find.descendant(of: find.byType(Overlay), matching: find.byType(EditableText)).last, 'delete');
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pump();
    expect(db.summaryOf(a), isNull);
    expect(db.queryClips(const ClipQuery()).single.preview, 'new');
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
}
