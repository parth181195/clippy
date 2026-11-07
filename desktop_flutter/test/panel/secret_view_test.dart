import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/data/settings_store.dart';
import 'package:clippy_desktop/panel/cards/clip_card.dart';
import 'package:clippy_desktop/panel/cards/hover_bar.dart';
import 'package:clippy_desktop/panel/cards/stage.dart';
import 'package:clippy_desktop/panel/panel_model.dart';
import 'package:clippy_desktop/sync/delivery.dart';
import 'package:clippy_desktop/panel/panel_view.dart';
import 'package:clippy_desktop/capture/secret.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const token = 'ghp_1a2B3c4D5e6F7g8H9i0JkLmNoPqRsTuVwXyZ';

void main() {
  late Directory tmp;
  late ClippyDb db;
  late PanelModel model;
  final sharing = ValueNotifier(false);
  final linux = TargetPlatformVariant.only(TargetPlatform.linux);
  final pasted = <String>[];
  late int secret;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-secret-');
    db = ClippyDb.open('${tmp.path}/c.db');
    sharing.value = false;
    model = PanelModel(db: db, screenSharing: sharing, toastFor: const Duration(milliseconds: 10));
    pasted.clear();
    db.insertClip(type: ContentType.text, content: utf8.encode('older'), mime: 'text/plain', preview: 'older', nowMs: 1);
    secret = db.insertClip(type: ContentType.text, content: utf8.encode(token), mime: 'text/plain', preview: token, nowMs: 2).id;
  });
  tearDown(() {
    model.dispose();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  Future<void> pump(WidgetTester t, {SettingsStore? store}) async {
    t.view.physicalSize = const Size(1920, 380);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    model.refresh();
    await t.pumpWidget(MaterialApp(
      theme: clippyTheme(ClippyColors.oled()),
      home: Scaffold(
        body: PanelView(model: model, db: db, controller: ScrollController(), panelChord: '', settings: store,
            on: PanelCallbacks(paste: (id, _) => pasted.add(db.textOf(id)!), hide: () {}, send: (_, {deviceId}) async => const Sent('Pixel 8'))),
      ),
    ));
    await t.pump();
  }

  Future<void> ctrlU(WidgetTester t) async {
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyU);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
  }

  testWidgets('a secret on the stage: no content, Reveal Ctrl U, no Send; Ctrl U reveals until hidden', (t) async {
    await pump(t);
    expect(model.selectedId, secret);
    expect(find.textContaining('ghp_'), findsNothing);
    final stage = t.widget<Stage>(find.byType(Stage));
    expect((stage.actions.secondary?.label, stage.actions.secondary?.keys, stage.actions.send), ('Reveal', 'Ctrl U', null));
    await ctrlU(t);
    expect(find.textContaining('ghp_'), findsWidgets);
    model.onHidden();
    await pump(t);
    expect(find.textContaining('ghp_'), findsNothing);
  }, variant: linux);

  testWidgets('a secret card: dots and the caption, and no Send on its hover bar', (t) async {
    await pump(t); // the secret is a card once the other clip is selected
    model.select(model.clips.firstWhere((c) => c.id != secret).id);
    await t.pump();
    final card = find.byWidgetPredicate((w) => w is ClipCard && w.clip.id == secret);
    expect(find.descendant(of: card, matching: find.text('Hidden · Ctrl U to reveal')), findsOneWidget);
    expect(find.descendant(of: card, matching: find.text('Never syncs to your phone')), findsOneWidget);
    expect(t.widget<ClipCard>(card).actions.onSend, isNull);
    expect(find.descendant(of: card, matching: find.byType(HoverBar)), findsNothing);
  });

  testWidgets('searching finds it without showing it', (t) async {
    await pump(t);
    model.setQuery('ghp');
    await t.pump();
    expect(model.clips.map((c) => c.id), [secret]);
    expect(find.textContaining('ghp_'), findsNothing);
  });

  testWidgets('while the screen is shared Ctrl U refuses and says why', (t) async {
    await pump(t);
    sharing.value = true;
    await ctrlU(t);
    expect(find.textContaining('ghp_'), findsNothing);
    expect(model.toast?.text, 'Can’t reveal while your screen is shared');
    await t.pump(const Duration(milliseconds: 50));
  }, variant: linux);

  testWidgets('Enter pastes the real content', (t) async {
    await pump(t);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(pasted, [token]);
  }, variant: linux);

  testWidgets('list rows show the masked look', (t) async {
    final store = SettingsStore(db);
    await t.runAsync(() => store.update((s) => s.copyWith(layout: 'sectioned', theme: 'oled')));
    await pump(t, store: store);
    expect(find.text('Hidden · Ctrl U to reveal'), findsOneWidget);
    expect(find.textContaining('ghp_'), findsNothing);
  });

  test('isMaskedClip: text and code only', () {
    ClipSummary c(ContentType type) => ClipSummary(id: 1, type: type, preview: token, sourceApp: null, isFavorite: false,
        isPinned: false, createdAt: 0, sourceDeviceName: null, hasThumbnail: false);
    expect([for (final t in [ContentType.text, ContentType.code, ContentType.link]) isMaskedClip(c(t))], [true, true, false]);
  });

  // Final review (M3): three places still showed a secret.
  testWidgets("Ctrl K's header, Edit and sharing don't show it", (t) async {
    await pump(t);
    model.openOverlay(Palette(clipId: secret));
    await t.pump();
    expect(find.textContaining('ghp_'), findsNothing);
    model.closeOverlay();
    model.startEdit(secret);
    await t.pump();
    expect(model.view, PanelScreen.list);
    expect(model.toast?.text, 'Reveal it first with Ctrl U');
    model.toggleReveal(secret);
    expect(model.isRevealed(secret), true);
    sharing.value = true; // sharing starts: it masks again
    expect(model.isRevealed(secret), false);
    await t.pump(const Duration(milliseconds: 50));
  });
}
