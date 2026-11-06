import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/panel/cards/clip_card.dart';
import 'package:clippy_desktop/panel/cards/stage.dart';
import 'package:clippy_desktop/panel/multi_footer.dart';
import 'package:clippy_desktop/panel/panel_model.dart';
import 'package:clippy_desktop/panel/panel_view.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  late ClippyDb db;
  late PanelModel model;
  final calls = <String>[];
  var at = 0;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-multi-');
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
    t.view.physicalSize = const Size(2560, 380);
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
            pasteText: (text, mode) => calls.add('paste text ${jsonEncode(text)}'),
            hide: () => calls.add('hide'),
          ),
        ),
      ),
    ));
  }

  Finder card(int id) => find.byWidgetPredicate((w) => (w is ClipCard && w.clip.id == id) || (w is Stage && w.clip.id == id));

  Future<void> click(WidgetTester t, int id, {LogicalKeyboardKey? holding}) async {
    if (holding != null) await t.sendKeyDownEvent(holding);
    await t.tap(card(id));
    if (holding != null) await t.sendKeyUpEvent(holding);
    await t.pump();
  }

  testWidgets('Ctrl+click toggles a clip; Shift+click adds the range from the anchor; a plain click clears (P04-09)',
      (t) async {
    final ids = [add('a'), add('b'), add('c'), add('d')]; // listed d, c, b, a
    await pump(t);
    await click(t, ids[2], holding: LogicalKeyboardKey.controlLeft);
    expect(model.chosen, [ids[2]]);
    await click(t, ids[0], holding: LogicalKeyboardKey.shiftLeft);
    expect(model.chosen, [ids[2], ids[1], ids[0]]);
    await click(t, ids[1], holding: LogicalKeyboardKey.controlLeft);
    expect(model.chosen, [ids[2], ids[0]]);
    await click(t, ids[3]);
    expect(model.chosen, isEmpty);
  });

  // S6: "The numbers are the paste order": the order the clips were chosen.
  testWidgets('chosen cards number the order they were chosen in; the stage gives way (P04-10 ~, S6)', (t) async {
    final a = add('a'), b = add('b');
    add('c');
    await pump(t);
    model.toggleChosen(a);
    model.toggleChosen(b);
    await t.pump();
    expect(find.byType(Stage), findsNothing);
    expect(t.widget<ClipCard>(card(a)).order, 1);
    expect(t.widget<ClipCard>(card(b)).order, 2);
  });

  testWidgets('the footer becomes the multi-select bar (P04-11 ~, X§3.4)', (t) async {
    final ids = [add('a'), add('b'), add('c')];
    await pump(t);
    for (final id in ids) {
      model.toggleChosen(id);
    }
    await t.pump();
    expect(find.byType(MultiFooter), findsOneWidget);
    expect(find.text('3 selected'), findsOneWidget);
    expect(find.text('Pasted in the order shown'), findsOneWidget);
    expect(find.text('Merge into a new clip'), findsOneWidget);
    expect(find.text('Paste all in order'), findsOneWidget);
    expect(find.textContaining('Send'), findsNothing); // M5
  });

  testWidgets('Enter pastes the chosen text-shaped clips joined by newlines in the order chosen, skipping images and '
      'files (P04-12 ~, S6)', (t) async {
    final a = add('first'), b = add('second');
    final img = db.insertClip(type: ContentType.image, content: utf8.encode('png'), mime: 'image/png', preview: 'Image',
        nowMs: ++at).id;
    await pump(t);
    for (final id in [a, img, b]) {
      model.toggleChosen(id);
    }
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(calls, ['paste text "first\\nsecond"']);
    expect(model.chosen, isEmpty);
  });

  testWidgets('Ctrl+M merges, toasts, and selects the new clip; one text clip warns instead (P04-13)', (t) async {
    final ids = [add('one'), add('two'), add('three')];
    await pump(t);
    for (final id in ids) {
      model.toggleChosen(id);
    }
    await t.pump();
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyM);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
    expect(model.toast?.text, 'Merged 3 clips into one');
    expect((model.selected?.preview, model.selected?.sourceApp), ('one\ntwo\nthree', 'Clippy (merged)'));
    expect(model.chosen, isEmpty);
    model.toggleChosen(ids[0]);
    model.mergeChosen();
    expect(model.toast?.tone, ToastTone.warn);
    await t.pump(const Duration(milliseconds: 50));
  });

  testWidgets('Delete deletes the chosen clips and keeps pinned and favourites (P04-14)', (t) async {
    final ids = [add('a'), add('b'), add('c')];
    db.togglePin(ids[0]);
    await pump(t);
    for (final id in ids) {
      model.toggleChosen(id);
    }
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.delete);
    await t.pump();
    expect(model.toast?.text, 'Deleted 2 · kept 1 pinned or favourite');
    expect(model.clips.map((c) => c.id), [ids[0]]);
    expect(model.chosen, isEmpty);
    await t.pump(const Duration(milliseconds: 50));
  });

  testWidgets('Esc clears the multi-selection first (PX-21)', (t) async {
    final a = add('a');
    await pump(t);
    model.toggleChosen(a);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(model.chosen, isEmpty);
    expect(calls, isEmpty);
  });
}
