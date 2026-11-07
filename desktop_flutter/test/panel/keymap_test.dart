import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/panel/panel_model.dart';
import 'package:clippy_desktop/panel/panel_view.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Every key test runs with the real search field focused (Review Focus 2):
/// "typing always searches", and list keys must work from inside the field.
void main() {
  late Directory tmp;
  late ClippyDb db;
  late PanelModel model;
  final calls = <String>[];
  var at = 0;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-keys-');
    db = ClippyDb.open('${tmp.path}/c.db');
    model = PanelModel(db: db);
    calls.clear();
    at = 0;
  });
  tearDown(() {
    model.dispose();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  int add(String s, {ContentType type = ContentType.text}) =>
      db.insertClip(type: type, content: utf8.encode(s), mime: 'text/plain', preview: s, nowMs: ++at).id;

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
            paste: (id, mode) => calls.add('paste $id ${mode.name}'),
            hide: () => calls.add('hide'),
            copyOnly: (id) => calls.add('copy $id'),
            open: (id) => calls.add('open $id'),
          ),
        ),
      ),
    ));
    await t.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'search', reason: 'search has focus');
  }

  String text(WidgetTester t) => t.widget<EditableText>(find.byType(EditableText)).controller.text;

  testWidgets('arrows move the selection while the caret stays in the search field', (t) async {
    add('a');
    add('b');
    add('c');
    await pump(t);
    expect(model.selected?.preview, 'c');
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(model.selected?.preview, 'b');
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    expect(model.selected?.preview, 'a');
    await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    expect(model.selected?.preview, 'c');
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'search');
  });

  testWidgets('Enter pastes the selected clip in normal mode; held Enter pastes once (key-repeat minor)', (t) async {
    final a = add('a');
    await pump(t);
    await t.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await t.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    await t.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    await t.sendKeyUpEvent(LogicalKeyboardKey.enter);
    expect(calls, ['paste $a normal']);
  });

  testWidgets('Shift+Enter pastes as plain text; Ctrl+Enter copies only and toasts "Copied" (P04-03, Call 14)',
      (t) async {
    final a = add('a');
    await pump(t);
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(calls, ['paste $a plainText', 'copy $a']);
    expect(model.toast?.text, 'Copied');
    await t.pump(const Duration(seconds: 3)); // let the toast's timer run out
  });

  testWidgets('plain-text paste is off for an image (Call 16)', (t) async {
    db.insertClip(type: ContentType.image, content: utf8.encode('png'), mime: 'image/png', preview: 'Image 2×2', nowMs: 99);
    await pump(t);
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(calls, isEmpty);
  });

  testWidgets('Backspace deletes query text; on an empty query it removes the token (P02-08)', (t) async {
    add('https://react.dev', type: ContentType.link);
    await pump(t);
    model.setType(ContentType.link);
    await t.enterText(find.byType(EditableText), 'ab');
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.backspace);
    await t.pump();
    expect((text(t), model.query, model.typeToken), ('a', 'a', ContentType.link));
    await t.sendKeyEvent(LogicalKeyboardKey.backspace);
    await t.pump();
    expect((model.query, model.typeToken), ('', ContentType.link));
    await t.sendKeyEvent(LogicalKeyboardKey.backspace);
    expect(model.typeToken, isNull);
  });

  testWidgets('typing searches; Ctrl+S favourites without typing "s" (PX-18, P02-12)', (t) async {
    final a = add('salt');
    await pump(t);
    await t.enterText(find.byType(EditableText), 'sa');
    await t.pump();
    expect(model.query, 'sa');
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyS);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
    expect(text(t), 'sa');
    expect(db.queryClips(const ClipQuery()).single.isFavorite, isTrue);
    expect(model.selectedId, a);
  });

  testWidgets('Ctrl+Shift+P pins; Ctrl+E opens the editor; Ctrl+K the palette; Ctrl+P the type menu', (t) async {
    final a = add('a');
    await pump(t);
    Future<void> chord(LogicalKeyboardKey k, {bool shift = false}) async {
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      if (shift) await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await t.sendKeyEvent(k);
      if (shift) await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pump();
    }

    await chord(LogicalKeyboardKey.keyP, shift: true);
    expect(db.queryClips(const ClipQuery()).single.isPinned, isTrue);
    await chord(LogicalKeyboardKey.keyK);
    expect(model.overlay, isA<Palette>());
    model.closeOverlay();
    await t.pump(); // the search field takes focus back on the next frame
    await chord(LogicalKeyboardKey.keyP);
    expect(model.overlay, isA<TypeMenu>());
    model.closeOverlay();
    await chord(LogicalKeyboardKey.keyE);
    expect((model.view, model.editingId), (PanelScreen.edit, a));
  });

  testWidgets('the type menu takes arrows and Enter while it is open', (t) async {
    add('a');
    await pump(t);
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyP);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown); // Text → Image
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown); // → Link
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pump();
    expect((model.typeToken, model.overlay), (ContentType.link, null));
    expect(calls, isEmpty);
  });

  testWidgets("the type menu's When group: arrows cross into it, Enter sets the date token and its chip shows",
      (t) async {
    add('a');
    await pump(t);
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyP);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
    expect(find.text('When'), findsOneWidget);
    for (var i = 0; i < 8; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown); // the seven types, then Today → Yesterday
    }
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pump();
    expect((model.typeToken, model.dateToken, model.overlay), (null, DateToken.yesterday, null));
    expect(find.text('date'), findsOneWidget);
    expect(find.text('Yesterday'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.backspace); // the query is empty: the token goes
    await t.pump();
    expect(model.dateToken, isNull);
  });

  testWidgets('Alt alone toggles Favourites; Alt with another key does not (P02-09)', (t) async {
    add('a');
    await pump(t);
    await t.sendKeyEvent(LogicalKeyboardKey.altLeft);
    expect(model.tab, PanelTab.favourites);
    await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    expect(model.tab, PanelTab.favourites);
  });

  testWidgets('? opens the sheet only on an empty query (Call 6)', (t) async {
    add('a');
    await pump(t);
    await t.sendKeyEvent(LogicalKeyboardKey.slash, character: '?');
    await t.pump();
    expect(model.overlay, isA<Sheet>());
    model.closeOverlay();
    model.setQuery('x');
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.slash, character: '?');
    expect(model.overlay, isNull);
  });

  testWidgets('Ctrl+3 pastes the third clip in list order (Call 7)', (t) async {
    add('a');
    final b = add('b');
    add('c');
    add('d'); // listed d, c, b, a
    await pump(t);
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.digit3);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(calls, ['paste $b normal']);
  });

  testWidgets('Esc clears the query, then hides (PX-21)', (t) async {
    add('a');
    await pump(t);
    await t.enterText(find.byType(EditableText), 'a');
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    expect((model.query, text(t)), ('', ''));
    expect(calls, isEmpty);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(calls, ['hide']);
  });

  testWidgets('Delete on a pinned clip toasts the warning; Shift+Delete deletes it (Call 13, P02-16)', (t) async {
    final a = add('a');
    db.togglePin(a);
    await pump(t);
    await t.sendKeyEvent(LogicalKeyboardKey.delete);
    expect(model.toast?.tone, ToastTone.warn);
    expect(model.clips, hasLength(1));
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.delete);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(model.clips, isEmpty);
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('Ctrl+O on a link opens it; on text it does nothing (PX-20 ~)', (t) async {
    add('plain');
    final l = add('https://react.dev', type: ContentType.link);
    await pump(t);
    Future<void> ctrlO() async {
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyO);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    }

    await ctrlO();
    model.move(1);
    await t.pump();
    await ctrlO();
    expect(calls, ['open $l']);
  });

  testWidgets('Shift+arrows extend the multi-selection (Call 18)', (t) async {
    add('a');
    add('b');
    add('c');
    await pump(t);
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(model.chosen, hasLength(2));
  });
}
