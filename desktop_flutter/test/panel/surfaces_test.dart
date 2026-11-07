import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/data/settings.dart';
import 'package:clippy_desktop/panel/empty_state.dart';
import 'package:clippy_desktop/panel/onboarding_tip.dart';
import 'package:clippy_desktop/panel/panel_model.dart';
import 'package:clippy_desktop/panel/panel_view.dart';
import 'package:clippy_desktop/panel/shortcuts_sheet.dart';
import 'package:clippy_desktop/panel/toast_view.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  late ClippyDb db;
  late PanelModel model;
  var at = 0;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-surfaces-');
    db = ClippyDb.open('${tmp.path}/c.db');
    db.setSetting('ui_tip_step', '3'); // tips done, unless a test says otherwise
    model = PanelModel(db: db, toastFor: const Duration(milliseconds: 100));
    at = 0;
  });
  tearDown(() {
    model.dispose();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  int add(String s, {ContentType type = ContentType.text}) =>
      db.insertClip(type: type, content: utf8.encode(s), mime: 'text/plain', preview: s, nowMs: ++at).id;

  Future<void> pump(WidgetTester t, {bool pair = false, String shotChord = ''}) async {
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
          pasteLastChord: 'Ctrl+Alt+V',
          screenshotChord: shotChord,
          showTips: true,
          on: PanelCallbacks(paste: (_, _) {}, hide: () {}, pair: pair ? () {} : null),
        ),
      ),
    ));
    await t.pump();
  }

  testWidgets('an empty history shows "Nothing copied yet" with the user\'s panel chord (P14-10 ~, Call 11)', (t) async {
    await pump(t);
    expect(find.byType(EmptyState), findsOneWidget);
    expect(find.text('Nothing copied yet'), findsOneWidget);
    expect(
        find.text('Copy anything, whether text, a link or a screenshot, and it appears here. '
            'Open Clippy any time with Ctrl Alt Shift V.'),
        findsOneWidget);
    expect(find.text('Pair a phone'), findsNothing); // M5
    await pump(t, pair: true);
    expect(find.text('Pair a phone'), findsOneWidget);
  });

  testWidgets('no matches shows the query, a hint and "Clear search Esc" (S9)', (t) async {
    add('https://react.dev', type: ContentType.link);
    await pump(t);
    model.setType(ContentType.link);
    model.setQuery('zzqxjv');
    await t.pump();
    expect(find.text('No matches for “zzqxjv”'), findsOneWidget);
    expect(find.text('Try a shorter word, or remove the Link filter.'), findsOneWidget);
    await t.tap(find.text('Clear search'));
    await t.pump();
    expect(model.query, '');
  });

  testWidgets('an empty Favourites tab shows "No favourites yet" with "Show all clips Alt" (S10)', (t) async {
    add('a');
    await pump(t);
    model.setTab(PanelTab.favourites);
    await t.pump();
    expect(find.text('No favourites yet'), findsOneWidget);
    expect(find.text('Select a clip and press Ctrl S to keep it here.'), findsOneWidget);
    await t.tap(find.text('Show all clips'));
    await t.pump();
    expect(model.tab, PanelTab.all);
  });

  testWidgets('an empty type token shows "No links yet" and a way to remove it (P14-11 ~)', (t) async {
    add('a');
    await pump(t);
    model.setType(ContentType.link);
    await t.pump();
    expect(find.text('No links yet'), findsOneWidget);
    await t.tap(find.text('Remove the Link filter'));
    await t.pump();
    expect(model.typeToken, isNull);
  });

  testWidgets('an empty date token says when, and its button removes the date first (plan 8 Call 4)', (t) async {
    add('from 1970'); // long before today
    await pump(t);
    model.setDate(DateToken.today);
    await t.pump();
    expect(find.text('Nothing from today'), findsOneWidget);
    model.setType(ContentType.link);
    await t.pump();
    expect(find.text('No links from today'), findsOneWidget);
    await t.tap(find.text('Remove the date filter'));
    await t.pump();
    expect((model.dateToken, model.typeToken), (null, ContentType.link));
    model.setDate(DateToken.week);
    model.setQuery('zz');
    await t.pump();
    expect(find.text('Try a shorter word, or remove a filter.'), findsOneWidget);
  });

  testWidgets('the first open shows tip 1; Next shows tip 2; Skip tips stores step 3 for good (Call 10)', (t) async {
    db.setSetting('ui_tip_step', '0');
    add('a');
    await pump(t);
    expect(find.byType(OnboardingTip), findsOneWidget);
    expect(find.text('Just start typing'), findsOneWidget);
    expect(find.text('Tip 1 of 3'), findsOneWidget);
    await t.tap(find.text('Next'));
    await t.pump();
    expect(find.text('Keep what matters'), findsOneWidget);
    expect(Settings.fromRows(db.settingsRows()).uiTipStep, 1);
    await t.tap(find.text('Skip tips'));
    await t.pump();
    expect(find.byType(OnboardingTip), findsNothing);
    expect(Settings.fromRows(db.settingsRows()).uiTipStep, 3);
    await pump(t); // shown again later
    expect(find.byType(OnboardingTip), findsNothing);
  });

  testWidgets("? shows the sheet with X§3.11's groups, minus later milestones' rows (P14-08 ~)", (t) async {
    add('a');
    await pump(t);
    await t.sendKeyEvent(LogicalKeyboardKey.slash, character: '?');
    await t.pump();
    expect(find.byType(ShortcutsSheet), findsOneWidget);
    for (final head in ['Find', 'Move and pick', 'Paste', 'Clip', 'Everything else']) {
      expect(find.descendant(of: find.byType(ShortcutsSheet), matching: find.text(head)), findsWidgets, reason: head);
    }
    expect(find.text('Reveal hidden'), findsNothing); // M3
    expect(find.text('Next code'), findsNothing); // M4
    expect(find.text('Send to phone'), findsOneWidget); // M5: "Phone and codes"
    expect(find.text('Pair a phone'), findsOneWidget);
    expect(find.text('Incognito'), findsNothing); // M3
  });

  testWidgets('"Everything else" lists Open Clippy and Paste last with the chords from settings (P14-08 ~)', (t) async {
    add('a');
    await pump(t);
    model.openOverlay(const Sheet());
    await t.pump();
    expect(find.text('Open Clippy'), findsOneWidget);
    expect(find.text('Ctrl Alt Shift V'), findsOneWidget);
    expect(find.text('Paste last'), findsOneWidget);
    expect(find.text('Ctrl Alt V'), findsOneWidget);
    expect(find.text('Take screenshot'), findsNothing); // listed only when set (M6)
    await pump(t, shotChord: 'Super+Shift+S');
    model.openOverlay(const Sheet());
    await t.pump();
    expect(find.text('Take screenshot'), findsOneWidget);
    expect(find.text('Super Shift S'), findsOneWidget);
  });

  testWidgets('Esc, ? or a click closes the sheet', (t) async {
    add('a');
    await pump(t);
    for (final close in <Future<void> Function()>[
      () => t.sendKeyEvent(LogicalKeyboardKey.escape),
      () => t.sendKeyEvent(LogicalKeyboardKey.slash, character: '?'),
      () => t.tap(find.byType(ShortcutsSheet)),
    ]) {
      model.openOverlay(const Sheet());
      await t.pump();
      await close();
      await t.pump();
      expect(model.overlay, isNull);
    }
  });

  testWidgets('a toast shows bottom-right in its tone until its time is up (PX-25, X§3.10)', (t) async {
    add('a');
    await pump(t);
    model.showToast('Merged 3 clips into one');
    await t.pump();
    expect(find.byType(ToastView), findsOneWidget);
    final r = t.getRect(find.text('Merged 3 clips into one'));
    expect(r.right, greaterThan(1920 - 200));
    expect(r.bottom, greaterThan(300));
    model.showToast("Couldn't do that", tone: ToastTone.warn);
    await t.pump();
    expect(t.widget<Text>(find.text("Couldn't do that")).style?.color, ClippyColors.oled().warnt);
    await t.pump(const Duration(milliseconds: 200));
    expect(find.text("Couldn't do that"), findsNothing);
  });
}
