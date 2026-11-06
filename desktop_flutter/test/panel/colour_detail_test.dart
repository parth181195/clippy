import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/panel/clip_meta.dart';
import 'package:clippy_desktop/panel/colour_detail.dart';
import 'package:clippy_desktop/panel/panel_model.dart';
import 'package:clippy_desktop/panel/panel_view.dart';
import 'package:clippy_desktop/ui/primitives.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  late ClippyDb db;
  late PanelModel model;
  final copied = <String>[];
  final pasted = <int>[];
  final linux = TargetPlatformVariant.only(TargetPlatform.linux);
  var at = 0;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-colour-');
    db = ClippyDb.open('${tmp.path}/c.db');
    model = PanelModel(db: db, toastFor: const Duration(milliseconds: 10));
    copied.clear();
    pasted.clear();
  });
  tearDown(() {
    model.dispose();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  int add(String s, ContentType type) =>
      db.insertClip(type: type, content: utf8.encode(s), mime: 'text/plain', preview: s, nowMs: ++at).id;

  Future<void> pump(WidgetTester t) async {
    t.view.physicalSize = const Size(1920, 380);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    model.refresh();
    await t.pumpWidget(MaterialApp(
      theme: clippyTheme(ClippyColors.oled()),
      home: Scaffold(
        body: PanelView(model: model, db: db, controller: ScrollController(), panelChord: '',
            on: PanelCallbacks(paste: (id, _) => pasted.add(id), hide: () {}, copyText: (s) async => copied.add(s))),
      ),
    ));
    await t.pump();
  }

  Future<void> key(WidgetTester t, LogicalKeyboardKey k, {bool ctrl = false}) async {
    if (ctrl) await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(k);
    if (ctrl) await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
    await t.pump();
  }

  Finder detail() => find.byType(ColourDetail);

  testWidgets('Space with an empty query opens a colour; keys 1–4 copy, with the toast (S4, P07-02)', (t) async {
    add('#E95678', ContentType.color);
    await pump(t);
    await key(t, LogicalKeyboardKey.space);
    expect(detail(), findsOneWidget);
    expect(model.query, '');
    for (final k in [LogicalKeyboardKey.digit1, LogicalKeyboardKey.digit2, LogicalKeyboardKey.digit3, LogicalKeyboardKey.digit4]) {
      await key(t, k);
    }
    expect(copied, ['#E95678', 'rgb(233 86 120)', 'hsl(346 77% 63%)', 'oklch(66% 0.18 10)']);
    expect(model.toast?.text, 'Copied OKLCH oklch(66% 0.18 10)');
    expect([for (final h in t.widgetList<KeyHint>(find.byType(KeyHint))) '${h.label} ${h.keys}'],
        containsAllInOrder(['Paste ↵', 'Copy HEX 1', 'Actions Ctrl K']));
    await t.pump(const Duration(milliseconds: 50));
  }, variant: linux);

  testWidgets('a shade and a Copy as line copy on click; Enter pastes; Esc goes back, selection kept', (t) async {
    add('one', ContentType.text);
    final c = add('#E95678', ContentType.color);
    await pump(t);
    await key(t, LogicalKeyboardKey.space);
    await t.tap(find.byKey(const ValueKey('shade-#FADBE2')), kind: PointerDeviceKind.mouse);
    await t.tap(find.text('bg-[#E95678]'), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(copied, ['#FADBE2', 'bg-[#E95678]']);
    await key(t, LogicalKeyboardKey.enter);
    expect(pasted, [c]);
    await key(t, LogicalKeyboardKey.escape);
    expect(detail(), findsNothing);
    expect(model.selectedId, c);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'search');
    await t.pump(const Duration(milliseconds: 50));
  }, variant: linux);

  testWidgets('Space types a space with a query, or on another type; Ctrl+Space opens a colour anyway', (t) async {
    add('#E95678', ContentType.color);
    await pump(t);
    await t.enterText(find.byType(EditableText), '#e9');
    await t.pump();
    await key(t, LogicalKeyboardKey.space, ctrl: true);
    expect(detail(), findsOneWidget);
    await key(t, LogicalKeyboardKey.escape);
    model.setQuery('');
    final words = add('plain words', ContentType.text);
    model.refresh();
    model.select(words);
    await t.pump();
    await key(t, LogicalKeyboardKey.space);
    expect(detail(), findsNothing);
  }, variant: linux);

  testWidgets('Ctrl E on a colour opens it, rgb() clips too (P07-06 ~); junk says so', (t) async {
    add('rgb(233, 86, 120)', ContentType.color);
    await pump(t);
    await key(t, LogicalKeyboardKey.keyE, ctrl: true);
    expect(detail(), findsOneWidget);
    expect(find.text('#E95678'), findsWidgets);
    await key(t, LogicalKeyboardKey.escape);
    add('#zzz', ContentType.color);
    model.refresh();
    await t.pump();
    model.openColour(model.clips.first.id);
    await t.pump();
    expect(detail(), findsNothing);
    expect(model.toast?.text, 'That isn’t a colour Clippy can read');
    await t.pump(const Duration(milliseconds: 50));
  }, variant: linux);

  testWidgets('contrast tiles and shades read as S4', (t) async {
    add('#E95678', ContentType.color);
    await pump(t);
    model.openColour(model.clips.first.id);
    await t.pump();
    expect(find.text('On black · 6.1:1 · AA'), findsOneWidget);
    expect(find.text('On white · 3.5:1 · large only'), findsOneWidget);
    expect(find.byKey(const ValueKey('shade-#E95678')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  // Final review (M3): its clip deleted, colour detail left the panel keyless.
  testWidgets('colour detail closes when its clip goes', (t) async {
    final id = add('#E95678', ContentType.color);
    await pump(t);
    model.openColour(id);
    await t.pump();
    db.deleteClip(id, force: true);
    model.refresh();
    await t.pump();
    expect(model.view, PanelScreen.list);
    expect(find.byType(ColourDetail), findsNothing);
  });

  test("a colour with out-of-range numbers isn't a colour", () {
    expect(parseCssColor('rgb(1e999 0 0)'), isNull);
  });
}
