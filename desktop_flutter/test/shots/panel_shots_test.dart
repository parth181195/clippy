import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/sync/delivery.dart';
import 'package:clippy_desktop/actions/run_action.dart';
import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/app/incognito.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/data/settings_store.dart';
import 'package:clippy_desktop/panel/panel_model.dart';
import 'package:clippy_desktop/panel/panel_view.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'shots.dart';

/// The whole panel against Panel v2's frames: B1/A1 (Cards, stage), B5
/// (1440), S1 (a token, a query, matches highlighted).
void main() {
  setUpAll(loadSystemFonts);

  late Directory tmp;
  late ClippyDb db;
  late PanelModel model;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-panel-shots-');
    db = ClippyDb.open('${tmp.path}/c.db');
    model = PanelModel(db: db, now: () => shotNow);
  });
  tearDown(() {
    model.dispose();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  Future<void> decode(WidgetTester t) async {
    for (var i = 0; i < 6; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
      await t.pump();
    }
  }

  Widget panel({bool tips = false, ClippyColors? colors, SettingsStore? store}) => MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: clippyTheme(colors ?? ClippyColors.oled()),
        home: Scaffold(
          body: PanelView(
            model: model,
            db: db,
            controller: ScrollController(),
            panelChord: 'Ctrl+Alt+Shift+V',
            pasteLastChord: 'Ctrl+Alt+V',
            showTips: tips,
            settings: store,
            on: PanelCallbacks(paste: (_, _) {}, hide: () {}, open: (_) {}, copyOnly: (_) {}, incognito: () {},
                settings: () {}, send: (_, {deviceId}) async => const Sent('Pixel 8'),
                phones: () => const [(deviceId: 'p1', name: 'Pixel 8', connected: true)],
                runAction: (_, _) async => const ActionOk()),
          ),
        ),
      );

  for (final (name, width) in [('panel-b1', 1920.0), ('panel-a1', 2560.0), ('panel-b5', 1440.0)]) {
    testWidgets('$name: Cards with the stage at ${width.round()}', (t) async {
      seedShotHistory(db);
      model.refresh();
      await shoot(t, panel(), Size(width, 380), name, settle: () => decode(t));
    }, skip: shotsSkip != null);
  }

  testWidgets('panel-s1: a token, a query, matches highlighted', (t) async {
    seedShotHistory(db);
    var at = shotNow.millisecondsSinceEpoch;
    for (final u in ['https://react.dev/learn/thinking-in-react', 'https://github.com/pmndrs/react-three-fiber']) {
      db.insertClip(type: ContentType.link, content: utf8.encode(u), mime: 'text/plain', preview: u,
          sourceApp: 'google-chrome', nowMs: at -= 60000);
    }
    model.setType(ContentType.link);
    model.setQuery('react');
    await shoot(t, panel(), const Size(1920, 380), 'panel-s1', settle: () async {
      await t.enterText(find.byType(EditableText), 'react');
      await decode(t);
    });
  }, skip: shotsSkip != null);

  testWidgets('panel-type-menu: Ctrl P with the When group (plan 8 Call 4)', (t) async {
    seedShotHistory(db);
    model.refresh();
    model.openOverlay(const TypeMenu());
    await shoot(t, panel(), const Size(1920, 380), 'panel-type-menu', settle: () => decode(t));
  }, skip: shotsSkip != null);

  testWidgets('panel-s1-date: type and date tokens, as S1 draws them', (t) async {
    seedShotHistory(db);
    model.setType(ContentType.link);
    model.setDate(DateToken.today);
    await shoot(t, panel(), const Size(1920, 380), 'panel-s1-date', settle: () => decode(t));
  }, skip: shotsSkip != null);

  testWidgets('panel-s5: edit before paste', (t) async {
    seedShotHistory(db);
    model.refresh();
    final slack = model.clips.firstWhere((c) => c.sourceApp == 'com.slack.Slack' && c.type == ContentType.text).id;
    model.startEdit(slack);
    await shoot(t, panel(), const Size(1920, 380), 'panel-s5', settle: () async {
      await t.pump(const Duration(milliseconds: 5));
      await decode(t);
    });
  }, skip: shotsSkip != null);

  testWidgets('panel-s2: the right-click menu', (t) async {
    seedShotHistory(db);
    db.insertAction(type: ContentType.link, label: 'Open in Firefox', command: 'firefox');
    model.refresh();
    model.openOverlay(ContextMenu(clipId: model.clips.first.id, at: const Offset(196, 96)));
    await shoot(t, panel(), const Size(1920, 380), 'panel-s2', settle: () => decode(t));
  }, skip: shotsSkip != null);

  testWidgets('panel-s3: the Ctrl K palette', (t) async {
    seedShotHistory(db);
    db.insertAction(type: ContentType.link, label: 'Open in Firefox', command: 'firefox');
    model.refresh();
    model.openOverlay(const Palette());
    await shoot(t, panel(), const Size(1920, 380), 'panel-s3', settle: () => decode(t));
  }, skip: shotsSkip != null);

  testWidgets('panel-s6: multi-select', (t) async {
    seedShotHistory(db);
    model.refresh();
    for (final i in [2, 5, 6]) {
      model.toggleChosen(model.clips[i].id);
    }
    await shoot(t, panel(), const Size(1920, 380), 'panel-s6', settle: () => decode(t));
  }, skip: shotsSkip != null);

  testWidgets('panel-s8: first run', (t) async {
    model.refresh();
    await shoot(t, panel(), const Size(1920, 380), 'panel-s8');
  }, skip: shotsSkip != null);

  testWidgets('panel-s9: no results', (t) async {
    seedShotHistory(db);
    model.setType(ContentType.link);
    model.setQuery('zzqxjv');
    await shoot(t, panel(), const Size(1920, 380), 'panel-s9', settle: () async {
      await t.enterText(find.byType(EditableText), 'zzqxjv');
    });
  }, skip: shotsSkip != null);

  testWidgets('panel-s10: nothing for this filter', (t) async {
    db.insertClip(type: ContentType.text, content: utf8.encode('x'), mime: 'text/plain', preview: 'x', nowMs: 1);
    model.setTab(PanelTab.favourites);
    await shoot(t, panel(), const Size(1920, 380), 'panel-s10');
  }, skip: shotsSkip != null);

  testWidgets('panel-s13: onboarding tip', (t) async {
    seedShotHistory(db);
    db.setSetting('ui_tip_step', '0');
    model.refresh();
    await shoot(t, panel(tips: true), const Size(1920, 380), 'panel-s13', settle: () => decode(t));
  }, skip: shotsSkip != null);

  testWidgets('panel-s14: shortcuts sheet', (t) async {
    seedShotHistory(db);
    model.refresh();
    model.openOverlay(const Sheet());
    await shoot(t, panel(), const Size(1920, 380), 'panel-s14');
  }, skip: shotsSkip != null);

  testWidgets('panel-s15: toasts', (t) async {
    seedShotHistory(db);
    model.refresh();
    model.showToast('Merged 3 clips into one');
    await shoot(t, panel(), const Size(1920, 380), 'panel-s15', settle: () => decode(t));
    await t.pump(const Duration(seconds: 3));
  }, skip: shotsSkip != null);

  for (final (name, colors) in [
    ('panel-t1-dark', ClippyColors.dark()),
    ('panel-t2-light', ClippyColors.light()),
    ('panel-t3-accent', ClippyColors.oled().withAccent(const Color(0xFF6FB4E6))),
  ]) {
    testWidgets('$name: the theme on B1', (t) async {
      seedShotHistory(db);
      model.refresh();
      await shoot(t, panel(colors: colors), const Size(1920, 380), name, settle: () => decode(t));
    }, skip: shotsSkip != null);
  }

  // Each reference selects a different clip: B2 the phone shot, B3 the Slack
  // text, B4 the link.
  for (final (layout, pick) in [('mosaic', 3), ('sectioned', 2), ('spotlight', 0)]) {
    testWidgets('panel-$layout: B1 as $layout', (t) async {
      seedShotHistory(db);
      final store = SettingsStore(db);
      await t.runAsync(() => store.update((s) => s.copyWith(layout: layout, theme: 'oled')));
      model.refresh();
      model.select(model.clips[pick].id);
      await shoot(t, panel(store: store), const Size(1920, 380), 'panel-$layout', settle: () => decode(t));
    }, skip: shotsSkip != null);
  }

  testWidgets('panel-vertical: V1, docked left', (t) async {
    seedShotHistory(db);
    final store = SettingsStore(db);
    await t.runAsync(() => store.update((s) => s.copyWith(panelPosition: 'left', theme: 'oled')));
    model.refresh();
    model.select(model.clips[6].id); // the GitHub link, as in V1
    await shoot(t, panel(store: store), const Size(420, 1440), 'panel-vertical', settle: () => decode(t));
  }, skip: shotsSkip != null);

  // Settings has no design reference (plan 2b Call 1): these are for review.
  for (final section in ['general', 'layout', 'shortcuts', 'actions']) {
    testWidgets('settings-$section', (t) async {
      seedShotHistory(db);
      final store = SettingsStore(db);
      await t.runAsync(() => store.update((s) => s.copyWith(theme: 'oled', uiSettingsSection: section)));
      model.refresh();
      model.openSettings();
      await shoot(t, panel(store: store), const Size(1920, 380), 'settings-$section', settle: () => decode(t));
    }, skip: shotsSkip != null);
  }

  testWidgets('panel-incognito: S7', (t) async {
    seedShotHistory(db);
    final incognito = Incognito(autoOff: () => const Duration(minutes: 5), now: () => DateTime(2026, 11, 6, 18));
    incognito.toggle();
    model.refresh();
    await shoot(
        t,
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: clippyTheme(ClippyColors.oled()),
          home: Scaffold(
            body: PanelView(model: model, db: db, controller: ScrollController(), panelChord: 'Ctrl+Alt+Shift+V',
                incognito: incognito,
                on: PanelCallbacks(paste: (_, _) {}, hide: () {}, incognito: incognito.toggle, settings: () {})),
          ),
        ),
        const Size(1920, 380),
        'panel-incognito',
        settle: () => decode(t));
    incognito.resume();
  }, skip: shotsSkip != null);

  testWidgets('colour-detail: S4', (t) async {
    final id = db.insertClip(type: ContentType.color, content: utf8.encode('#E95678'), mime: 'text/plain',
        preview: '#E95678', sourceApp: 'com.figma.Desktop', nowMs: DateTime(2026, 11, 6, 17, 26).millisecondsSinceEpoch).id;
    model.refresh();
    model.openColour(id);
    await shoot(t, panel(), const Size(1920, 380), 'colour-detail', settle: () => decode(t));
  }, skip: shotsSkip != null);
}
