import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/panel/cards/clip_card.dart';
import 'package:clippy_desktop/panel/cards/stage.dart';
import 'package:clippy_desktop/panel/panel_model.dart';
import 'package:clippy_desktop/panel/panel_view.dart';
import 'package:clippy_desktop/panel/toast_view.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Plan 2a's deferred minors (final review), each pinned before its fix.
void main() {
  late Directory tmp;
  late ClippyDb db;
  late PanelModel model;
  final calls = <String>[];
  var at = 0;
  final linux = TargetPlatformVariant.only(TargetPlatform.linux);

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-minors-');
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
            pasteText: (text, mode) => calls.add('paste text'),
            hide: () => calls.add('hide'),
          ),
        ),
      ),
    ));
    await t.pump();
  }

  testWidgets('behind the shortcuts sheet, Del and Enter do nothing; Esc closes it', (t) async {
    add('a');
    await pump(t);
    model.openOverlay(const Sheet());
    await t.pump();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.delete);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    expect((db.queryClips(const ClipQuery()).length, calls.length), (1, 0));
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    expect(model.overlay, isNull);
  }, variant: linux);

  testWidgets('with the type menu open, Del does not delete a clip; a click outside closes it', (t) async {
    add('a');
    await pump(t);
    model.openOverlay(const TypeMenu());
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.delete);
    expect(db.queryClips(const ClipQuery()), hasLength(1));
    await t.tapAt(const Offset(1500, 300), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(model.overlay, isNull);
  }, variant: linux);

  testWidgets('Del inside a query deletes the next character, not the clip', (t) async {
    add('alpha');
    await pump(t);
    await t.enterText(find.byType(EditableText), 'al');
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.home);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.delete);
    await t.pump();
    expect(db.queryClips(const ClipQuery()), hasLength(1));
    expect(model.query, 'l');
  }, variant: linux);

  testWidgets('Enter on the menu after its clip is gone just closes it', (t) async {
    final a = add('a');
    await pump(t);
    await t.tap(find.byType(Stage), buttons: kSecondaryButton, kind: PointerDeviceKind.mouse);
    await t.pump();
    db.deleteClip(a, force: true); // pruned meanwhile
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pump();
    expect(t.takeException(), isNull);
    expect(model.overlay, isNull);
  }, variant: linux);

  testWidgets('a long toast is at most 640 wide and ends in an ellipsis', (t) async {
    add('a');
    await pump(t);
    model.showToast('Action failed: ${'x' * 400}', tone: ToastTone.warn);
    await t.pump();
    expect(t.takeException(), isNull);
    expect(t.getSize(find.byType(ToastView)).width, lessThanOrEqualTo(640));
    await t.pump(const Duration(milliseconds: 50));
  });

  testWidgets('the merge toast counts the text clips merged', (t) async {
    final a = add('one'), b = add('two');
    final img = db.insertClip(type: ContentType.image, content: utf8.encode('png'), mime: 'image/png', preview: 'Image',
        nowMs: ++at).id;
    await pump(t);
    for (final id in [a, img, b]) {
      model.toggleChosen(id);
    }
    model.mergeChosen();
    expect(model.toast?.text, 'Merged 2 clips into one');
    await t.pump(const Duration(milliseconds: 50));
  });

  testWidgets('paste all with only images says why and keeps the selection', (t) async {
    final img = db.insertClip(type: ContentType.image, content: utf8.encode('png'), mime: 'image/png', preview: 'Image',
        nowMs: ++at).id;
    add('a');
    await pump(t);
    model.toggleChosen(img);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(calls, isEmpty);
    expect(model.toast?.text, "Nothing to paste: images and files can't be joined");
    expect(model.chosen, [img]);
    await t.pump(const Duration(milliseconds: 50));
  }, variant: linux);

  testWidgets('saving an edit whose original was pruned keeps its type', (t) async {
    final a = add('https://a.dev', type: ContentType.link);
    await pump(t);
    model.startEdit(a);
    await t.pump();
    await t.pump(const Duration(milliseconds: 1));
    db.deleteClip(a, force: true);
    await t.enterText(find.byType(EditableText).last, 'https://b.dev');
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyS);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
    expect(t.takeException(), isNull);
    final c = db.queryClips(const ClipQuery()).single;
    expect((c.preview, c.type), ('https://b.dev', ContentType.link));
  }, variant: linux);

  testWidgets('Enter on a Tab-focused button presses it instead of pasting', (t) async {
    add('a');
    await pump(t);
    await t.sendKeyEvent(LogicalKeyboardKey.tab); // All
    await t.sendKeyEvent(LogicalKeyboardKey.tab); // Favourites
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pump();
    expect(calls, isEmpty);
    expect(model.tab, PanelTab.favourites);
  }, variant: linux);

  testWidgets('a mouse click on a card in the Favourites tab still keeps search focus', (t) async {
    final a = add('a');
    db.toggleFavorite(a);
    add('b');
    await pump(t);
    model.setTab(PanelTab.favourites);
    await t.pump();
    await t.tap(find.byType(Stage), kind: PointerDeviceKind.mouse);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'search');
    expect(find.byType(ClipCard), findsNothing);
  }, variant: linux);
}
