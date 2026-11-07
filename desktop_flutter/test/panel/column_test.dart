import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/app/incognito.dart';
import 'package:clippy_desktop/codes/codes_controller.dart';
import 'package:clippy_desktop/codes/codes_service.dart';
import 'package:clippy_desktop/codes/otp.dart';
import 'package:clippy_desktop/codes/safe_storage.dart';
import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/data/settings.dart';
import 'package:clippy_desktop/data/settings_store.dart';
import 'package:clippy_desktop/panel/panel_model.dart';
import 'package:clippy_desktop/panel/panel_view.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../shots/shots.dart' show loadSystemFonts;

/// The docked column (V1, 420 wide; plan 8 Call 5): every surface lays out
/// without overflow, docked left and right, in OLED and Light, and shows what
/// it's for. The pair view and the transfers pane have their own column tests
/// (pair_view_test, transfers_pane_test). Text is measured in the system's own
/// fonts (Ubuntu Sans, as the shots load them): the test font draws every
/// glyph a full em wide, about twice the real width.
void main() {
  setUpAll(loadSystemFonts);
  late Directory tmp;
  late ClippyDb db;
  late PanelModel model;
  late SettingsStore store;
  late CodesService codes;
  late CodesController k;
  var at = DateTime(2026, 11, 7, 12).millisecondsSinceEpoch;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-column-');
    Directory('${tmp.path}/Downloads').createSync();
    db = ClippyDb.open('${tmp.path}/c.db');
    db.setSetting('ui_tip_step', '3');
    model = PanelModel(db: db, hasCodes: true, now: () => DateTime(2026, 11, 7, 12));
    store = SettingsStore(db);
    codes = CodesService(db: db, storage: SafeStorage.withPassword('pw'), settings: () => const Settings(),
        writeText: (_) async {}, readText: () async => null, nowMs: () => 59000);
    k = CodesController(codes: codes, model: model, settings: () => const Settings(), pasteText: (_, _) {},
        focusedAppName: () => 'Firefox', downloads: '${tmp.path}/Downloads', nowMs: () => 59000);
    for (final (i, s) in ['Flutter desktop on GTK · Dart isolates for the clipboard watcher · GJS GNOME Shell '
            'extension over D-Bus', 'https://github.com/parth181195/clippy', 'cargo build --release'].indexed) {
      db.insertClip(type: i == 1 ? ContentType.link : ContentType.text, content: utf8.encode(s), mime: 'text/plain',
          preview: s, sourceApp: 'com.slack.Slack', nowMs: at += 60000);
    }
    db.insertClip(type: ContentType.color, content: utf8.encode('#E95678'), mime: 'text/plain', preview: '#E95678',
        nowMs: at += 60000);
    codes.add(CodeInput(issuer: 'GitHub', account: 'parth181195', secret: 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ',
        kind: OtpKind.totp, algorithm: OtpAlgorithm.sha1, digits: 6, period: 30));
  });
  tearDown(() {
    k.dispose();
    codes.dispose();
    model.dispose();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  Future<void> pump(WidgetTester t, String side, ClippyColors colors, {bool tips = false, Incognito? incognito}) async {
    t.view.physicalSize = const Size(420, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.runAsync(() => store.update((s) => s.copyWith(panelPosition: side)));
    model.refresh();
    await t.pumpWidget(MaterialApp(
      theme: clippyTheme(colors),
      home: Scaffold(
        body: PanelView(
          model: model,
          db: db,
          controller: ScrollController(),
          panelChord: 'Ctrl+Alt+Shift+V',
          pasteLastChord: 'Ctrl+Alt+V',
          settings: store,
          codes: k,
          showTips: tips,
          incognito: incognito,
          on: PanelCallbacks(paste: (_, _) {}, hide: () {}, open: (_) {}, copyOnly: (_) {}, incognito: () {},
              settings: model.toggleSettings),
        ),
      ),
    ));
    await t.pump();
  }

  Future<void> chord(WidgetTester t, LogicalKeyboardKey key, {bool shift = false}) async {
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    if (shift) await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(key);
    if (shift) await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
  }

  int clip(String start) => model.clips.firstWhere((c) => c.preview.startsWith(start)).id;

  // An overflow, with the widget that caused it.
  void noOverflow(WidgetTester t) {
    final e = t.takeException();
    expect(e, isNull, reason: e is FlutterError ? e.toStringDeep().split('\n').take(12).join('\n') : '$e');
  }

  // Each surface: how to open it, and text that shows it's there.
  final surfaces = <(String, Future<void> Function(WidgetTester), List<String>)>[
    ('the palette (Ctrl K, as the app opens it)', (t) => chord(t, LogicalKeyboardKey.keyK), ['Clip', 'Clippy']),
    ('the shortcuts sheet', (t) async {
      model.openOverlay(const Sheet());
      await t.pump();
    }, ['Find', 'Move and pick', 'Paste', 'Phone and codes', 'Everything else']),
    ('the editor', (t) async {
      model.startEdit(clip('Flutter desktop'));
      await t.pump(const Duration(milliseconds: 5));
      await t.pump();
    }, ['Save', 'Cancel']),
    ('colour detail', (t) async {
      model.openColour(clip('#E95678'));
      await t.pump();
    }, ['HEX', 'RGB', 'OKLCH']),
    ('the codes tab', (t) async {
      model.setTab(PanelTab.codes);
      await t.pump();
    }, ['GitHub', '287 082']),
    ('add a code', (t) async {
      model.openCodesScreen(PanelScreen.codesAdd);
      await t.pump();
    }, ['Add a code']),
    ('import codes', (t) async {
      model.openCodesScreen(PanelScreen.codesImport);
      await t.pump();
    }, ['Open']),
    ('manage codes', (t) async {
      model.openCodesScreen(PanelScreen.codesManage);
      await t.pump();
    }, ['Manage codes', 'GitHub', 'Rename']),
    ('multi-select', (t) async {
      for (final c in model.clips.take(3)) {
        model.toggleChosen(c.id);
      }
      await t.pump();
    }, ['Paste all in order']),
    ('the type menu', (t) => chord(t, LogicalKeyboardKey.keyP), ['Type', 'When', 'Last 30 days']),
    for (final section in ['general', 'shortcuts', 'exclusions', 'layout', 'actions'])
      ('Settings → $section', (t) async {
        await t.runAsync(() => store.update((s) => s.copyWith(uiSettingsSection: section)));
        model.openSettings();
        await t.pump();
      }, ['Settings']),
  ];

  for (final side in ['left', 'right']) {
    for (final (theme, colors) in [('OLED', ClippyColors.oled()), ('Light', ClippyColors.light())]) {
      for (final (name, open, texts) in surfaces) {
        testWidgets('docked $side, $theme: $name lays out in 420 px', (t) async {
          await pump(t, side, colors);
          await open(t);
          await t.pump(const Duration(milliseconds: 50));
          noOverflow(t);
          for (final text in texts) {
            expect(find.textContaining(text), findsWidgets, reason: '"$text" on $name');
          }
        });
      }

      testWidgets('docked $side, $theme: the first tip sits under the two-row header', (t) async {
        db.setSetting('ui_tip_step', '0');
        await pump(t, side, colors, tips: true);
        noOverflow(t);
        final tip = t.getRect(find.byKey(const ValueKey('onboarding-tip')));
        final tabs = t.getRect(find.text('Favourites'));
        expect(tip.top, greaterThan(tabs.bottom), reason: 'the tip leaves the tabs visible');
        expect((tip.left >= 0, tip.right <= 420), (true, true));
      });

      testWidgets('docked $side, $theme: incognito lays out in 420 px', (t) async {
        final incognito = Incognito(autoOff: () => const Duration(minutes: 5), now: () => DateTime(2026, 11, 7, 12));
        incognito.toggle();
        await pump(t, side, colors, incognito: incognito);
        noOverflow(t);
        expect(find.textContaining('Resume'), findsWidgets);
        expect(find.text('Clippy isn’t saving or syncing new copies.'), findsOneWidget);
        final msg = t.getSize(find.text('Clippy isn’t saving or syncing new copies.'));
        expect(msg.width, greaterThan(100), reason: 'the message keeps room to be read');
        incognito.resume();
      });
    }
  }
}
