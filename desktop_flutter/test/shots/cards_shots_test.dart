import 'dart:io';

import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/panel/cards/clip_card.dart';
import 'package:clippy_desktop/panel/cards/stage.dart';
import 'package:clippy_desktop/panel/strip_layout.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'shots.dart';

void main() {
  setUpAll(loadSystemFonts);

  late Directory tmp;
  late ClippyDb db;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-shots-');
    db = ClippyDb.open('${tmp.path}/c.db');
  });
  tearDown(() {
    db.close();
    tmp.deleteSync(recursive: true);
  });

  final noop = ClipCardActions(onFavourite: () {}, onPin: () {}, onEdit: () {}, onDelete: () {});

  Widget host(Widget child) => MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: clippyTheme(ClippyColors.oled()),
        home: Scaffold(body: child),
      );

  Future<void> decode(WidgetTester t) async {
    for (var i = 0; i < 6; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
      await t.pump();
    }
  }

  Stage stage(ClipSummary c) {
    final s = stageSecondaryFor(c.type);
    return Stage(
      db: db,
      clip: c,
      query: '',
      width: 620,
      now: shotNow,
      bar: noop,
      actions: StageActions(
        onPaste: () {},
        secondary: s == null ? null : (label: s.label, keys: s.keys, run: () {}),
        send: (label: 'Send to Pixel 8', run: () {}),
      ),
    );
  }

  testWidgets('the sample strip, as B1 draws it (1920 × 288 body)', (t) async {
    seedShotHistory(db);
    final clips = db.queryClips(const ClipQuery());
    final layout = StripLayout.compute(clips, stageIndex: 0, panelWidth: 1920);
    await shoot(
      t,
      host(SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (var i = 0; i < clips.length; i++) ...[
            if (i == 0)
              stage(clips[i])
            else
              ClipCard(db: db, clip: clips[i], query: '', hint: i < 9 ? i + 1 : null, hovered: i == 2,
                  actions: noop, now: shotNow),
            if (i == layout.hairlineAfter)
              Container(width: 1, height: 216, margin: const EdgeInsets.fromLTRB(16, 28, 4, 28),
                  color: ClippyColors.oled().ink(0.13))
            else
              const SizedBox(width: 12),
          ],
        ]),
      )),
      const Size(1920, 288),
      'cards-b1',
      settle: () => decode(t),
    );
  }, skip: shotsSkip != null);

  testWidgets('the stage for each type', (t) async {
    seedShotHistory(db);
    final clips = db.queryClips(const ClipQuery());
    final seen = <ContentType>{};
    final picks = [for (final c in clips) if (seen.add(c.type)) c];
    await shoot(
      t,
      host(Padding(
        padding: const EdgeInsets.all(16),
        child: Wrap(spacing: 16, runSpacing: 16, children: [for (final c in picks) stage(c)]),
      )),
      const Size(1952, 900),
      'stages',
      settle: () => decode(t),
    );
  }, skip: shotsSkip != null);
}
