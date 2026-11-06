import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/actions/run_action.dart';
import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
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

  Widget panel() => MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: clippyTheme(ClippyColors.oled()),
        home: Scaffold(
          body: PanelView(
            model: model,
            db: db,
            controller: ScrollController(),
            panelChord: 'Ctrl+Alt+Shift+V',
            on: PanelCallbacks(paste: (_, _) {}, hide: () {}, open: (_) {}, copyOnly: (_) {}, incognito: () {},
                settings: () {}, send: (_) {}, sendLabel: 'Send to Pixel 8',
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
}
