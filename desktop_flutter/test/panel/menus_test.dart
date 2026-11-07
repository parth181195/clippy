import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/actions/run_action.dart';
import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/panel/cards/clip_card.dart';
import 'package:clippy_desktop/panel/cards/stage.dart';
import 'package:clippy_desktop/panel/context_menu.dart';
import 'package:clippy_desktop/panel/menu_parts.dart';
import 'package:clippy_desktop/panel/palette.dart';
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
  final calls = <String>[];
  var outcome = const ActionOk() as ActionOutcome;
  var at = 0;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-menus-');
    db = ClippyDb.open('${tmp.path}/c.db');
    model = PanelModel(db: db, toastFor: const Duration(milliseconds: 10));
    calls.clear();
    outcome = const ActionOk();
    at = 0;
  });
  tearDown(() {
    model.dispose();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  int add(String s, {ContentType type = ContentType.text, String mime = 'text/plain'}) =>
      db.insertClip(type: type, content: utf8.encode(s), mime: mime, preview: s, nowMs: ++at).id;

  Future<void> pump(WidgetTester t, {bool shots = false, String shotKeys = ''}) async {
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
            runAction: (id, a) async {
              calls.add('run ${a.label} $id');
              return outcome;
            },
            takeScreenshot: shots ? () => calls.add('screenshot') : null,
            screenshotKeys: () => shotKeys,
          ),
        ),
      ),
    ));
  }

  List<String> rows(WidgetTester t, Type of) => [
        for (final w in t.widgetList<MenuRow>(
            find.descendant(of: find.byType(of), matching: find.byType(MenuRow, skipOffstage: false), skipOffstage: false)))
          w.keys.isEmpty ? w.label : '${w.label} · ${w.keys}',
      ];

  testWidgets("the menu lists the type's actions first, then Favourite, Pin to front, Edit, and Delete after a "
      'separator, each with its key (P03-27, S2)', (t) async {
    db.insertAction(type: ContentType.link, label: 'Open in Firefox', command: 'firefox');
    add('https://react.dev', type: ContentType.link);
    await pump(t);
    await t.tap(find.byType(Stage), buttons: kSecondaryButton);
    await t.pump();
    expect(rows(t, ContextMenuView), [
      'Open in browser · Ctrl O',
      'Open in Firefox',
      'Favourite · Ctrl S',
      'Pin to front · Ctrl Shift P',
      'Edit · Ctrl E',
      'Delete · Del',
    ]);
    expect(find.byKey(const ValueKey('menu-separator')), findsNWidgets(2));
    expect(find.textContaining('Send to'), findsNothing); // M5
  });

  testWidgets('choosing an action runs it; success hides the panel; failure toasts "Action failed: …" (PX-15)',
      (t) async {
    final id = add('https://react.dev', type: ContentType.link);
    await pump(t);
    await t.tap(find.byType(Stage), buttons: kSecondaryButton);
    await t.pump();
    await t.tap(find.text('Open in browser'));
    await t.pump();
    expect(calls, ['run Open in browser $id', 'hide']);
    expect(model.overlay, isNull);
    calls.clear();
    outcome = const ActionFailed('no browser');
    await t.tap(find.byType(Stage), buttons: kSecondaryButton);
    await t.pump();
    await t.tap(find.text('Open in browser'));
    await t.pump();
    expect(calls, ['run Open in browser $id']);
    expect(model.toast?.text, 'Action failed: no browser');
    await t.pump(const Duration(milliseconds: 50));
  });

  testWidgets('an action that asks (a clip starting with -) toasts the question and keeps the panel open', (t) async {
    final id = add('https://react.dev', type: ContentType.link);
    await pump(t);
    outcome = const ActionAsk('“Open in browser” would take this clip as an option. Run it again to go ahead.');
    await t.tap(find.byType(Stage), buttons: kSecondaryButton);
    await t.pump();
    await t.tap(find.text('Open in browser'));
    await t.pump();
    expect(calls, ['run Open in browser $id']);
    expect(model.toast?.text, '“Open in browser” would take this clip as an option. Run it again to go ahead.');
    expect(model.toast?.tone, ToastTone.warn);
    await t.pump(const Duration(milliseconds: 50));
  });

  testWidgets('the menu takes arrows, Enter and Esc', (t) async {
    final a = add('words');
    add('newer');
    await pump(t);
    await t.tap(find.byType(ClipCard).first, buttons: kSecondaryButton); // the older card
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown); // Favourite → Pin to front
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pump();
    expect(db.summaryOf(a)!.isPinned, isTrue);
    expect(model.overlay, isNull);
    await t.tap(find.byType(ClipCard).first, buttons: kSecondaryButton);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(model.overlay, isNull);
    expect(calls, isEmpty);
  });

  Future<void> palette(WidgetTester t) async {
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyK);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
  }

  testWidgets("Ctrl+K opens the palette with Clip, This <type> and Clippy, minus later milestones' rows (S3)",
      (t) async {
    add('https://react.dev', type: ContentType.link);
    await pump(t);
    await palette(t);
    expect(find.byType(PaletteView), findsOneWidget);
    expect(find.text('Clip'), findsOneWidget);
    expect(find.text('This link', skipOffstage: false), findsOneWidget);
    expect(find.text('Clippy', skipOffstage: false), findsOneWidget); // below the fold; the list scrolls
    expect(rows(t, PaletteView), [
      'Paste · ↵',
      'Paste as plain text · Shift ↵',
      'Copy only · Ctrl ↵',
      'Paste with Ctrl+Shift+V',
      'Favourite · Ctrl S',
      'Pin to front · Ctrl Shift P',
      'Edit before pasting · Ctrl E',
      'Delete · Del',
      'Open in browser · Ctrl O',
      'Keyboard shortcuts · ?',
    ]);
    expect(find.textContaining('Pair'), findsNothing);
    expect(find.textContaining('screenshot'), findsNothing);
    expect(find.textContaining('Pick colour'), findsNothing);
  });

  testWidgets('Take screenshot sits in the Clippy group, closes the palette and takes one; its hint is the chord (M6)',
      (t) async {
    add('hello');
    await pump(t, shots: true, shotKeys: 'Super Shift S');
    await palette(t);
    expect(rows(t, PaletteView), contains('Take screenshot · Super Shift S'));
    final clippy = rows(t, PaletteView).indexOf('Keyboard shortcuts · ?');
    expect(rows(t, PaletteView).indexOf('Take screenshot · Super Shift S'), lessThan(clippy));
    await t.enterText(find.descendant(of: find.byType(PaletteView), matching: find.byType(EditableText)), 'screens');
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pump();
    expect(find.byType(PaletteView), findsNothing);
    expect(calls, ['screenshot']);
    await pump(t, shots: true);
    await palette(t);
    expect(rows(t, PaletteView), contains('Take screenshot'));
  });

  testWidgets('typing filters palette rows; ↵ runs the selected row; Esc closes it', (t) async {
    final id = add('words');
    await pump(t);
    await palette(t);
    await t.enterText(find.descendant(of: find.byType(PaletteView), matching: find.byType(EditableText)), 'plain');
    await t.pump();
    expect(rows(t, PaletteView), ['Paste as plain text · Shift ↵']);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pump();
    expect(calls, ['paste $id plainText']);
    expect(model.overlay, isNull);
    await palette(t);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    expect(model.overlay, isNull);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'search');
  });

  testWidgets("the palette's context line is the selected clip's preview, ellipsised", (t) async {
    add('Building an interactive 3D event badge with React Three Fiber');
    await pump(t);
    await palette(t);
    expect(find.text('for “Building an interactive 3D event badge with React Three Fiber”'), findsOneWidget);
  });

  testWidgets('"Paste as plain text" is off for an image, and the note says why (Call 16)', (t) async {
    db.insertClip(type: ContentType.image, content: utf8.encode('png'), mime: 'image/png', preview: 'Image 2×2', nowMs: 9);
    await pump(t);
    await palette(t);
    final row = t.widget<MenuRow>(find.widgetWithText(MenuRow, 'Paste as plain text'));
    expect((row.enabled, row.note), (false, 'Images have no plain text'));
  });

  testWidgets('an emoji clip has no type group (PX-16)', (t) async {
    add('🫠', type: ContentType.emoji);
    await pump(t);
    await palette(t);
    expect(find.textContaining('This '), findsNothing);
  });

  // Re-graded from the final review: Ctrl+K is keyboard-first; the selected
  // row must stay in view as the arrows move it.
  testWidgets('the palette scrolls to keep the selected row in view', (t) async {
    db.insertAction(type: ContentType.link, label: 'Open in Firefox', command: 'firefox');
    add('https://react.dev', type: ContentType.link);
    await pump(t);
    await palette(t);
    for (var i = 0; i < 10; i++) { // the last of 11 rows
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pump();
    }
    await t.pump(); // the scroll lands on the next frame
    final selected = t.widgetList<MenuRow>(find.byType(MenuRow, skipOffstage: false)).firstWhere((r) => r.selected);
    final row = t.getRect(find.byWidget(selected));
    final list = t.getRect(find.descendant(of: find.byType(PaletteView), matching: find.byType(ListView)));
    expect(row.top, greaterThanOrEqualTo(list.top - 0.5));
    expect(row.bottom, lessThanOrEqualTo(list.bottom + 0.5));
  });
}
