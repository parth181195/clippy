import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/data/settings_store.dart';
import 'package:clippy_desktop/panel/context_menu.dart';
import 'package:clippy_desktop/panel/layouts/interactions.dart';
import 'package:clippy_desktop/panel/palette.dart';
import 'package:clippy_desktop/panel/panel_model.dart';
import 'package:clippy_desktop/panel/panel_view.dart';
import 'package:clippy_desktop/panel/sync_caption.dart';
import 'package:clippy_desktop/sync/delivery.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const token = 'ghp_1a2B3c4D5e6F7g8H9i0JkLmNoPqRsTuVwXyZ';

void main() {
  late Directory tmp;
  late ClippyDb db;
  late PanelModel model;
  late SettingsStore store;
  final linux = TargetPlatformVariant.only(TargetPlatform.linux);
  final sent = <(int, String?)>[];
  late SendResult Function(int id) result;
  var phones = <({String deviceId, String name, bool connected})>[];
  var deliveries = <int, Delivery>{};
  SyncCaption caption = const CaptionNone();
  late int a, b, c, secret, image;
  var paired = 0;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-send-');
    db = ClippyDb.open('${tmp.path}/c.db');
    model = PanelModel(db: db, toastFor: const Duration(seconds: 30));
    store = SettingsStore(db);
    sent.clear();
    deliveries = {};
    caption = const CaptionNone();
    paired = 0;
    phones = [(deviceId: 'p1', name: 'Pixel 8', connected: true)];
    result = (id) => id == secret ? const Refused('Hidden clips never sync to your phone') : const Sent('Pixel 8');
    int add(String text, int t, {ContentType type = ContentType.text, String? preview}) => db
        .insertClip(type: type, content: utf8.encode(text), mime: type == ContentType.image ? 'image/png' : 'text/plain',
            preview: preview ?? text, nowMs: t)
        .id;
    a = add('alpha', 1);
    b = add('beta', 2);
    c = add('gamma', 3);
    secret = add(token, 4);
    image = add('PNG', 5, type: ContentType.image, preview: 'Image 10×10');
  });
  tearDown(() {
    model.dispose();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  PanelCallbacks on() => PanelCallbacks(
        paste: (_, _) {},
        hide: () {},
        send: (id, {deviceId}) async {
          sent.add((id, deviceId));
          return result(id);
        },
        phones: () => phones,
        delivery: (id) => deliveries[id],
        caption: () => caption,
        retrySync: () async => null,
        pair: () => paired++,
      );

  Future<void> pump(WidgetTester t) async {
    t.view.physicalSize = const Size(1920, 420);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    model.refresh();
    await t.pumpWidget(MaterialApp(
      theme: clippyTheme(ClippyColors.oled()),
      home: Scaffold(body: PanelView(model: model, db: db, controller: ScrollController(), panelChord: '', settings: store, on: on())),
    ));
    await t.pump();
  }

  /// Unmounts (the caption's tick) and lets the toast's timer pass.
  Future<void> finish(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 31));
  }

  Finder inMenu(String text) => find.descendant(of: find.byType(ContextMenuView), matching: find.text(text));

  Future<void> chord(WidgetTester t, LogicalKeyboardKey k, {bool shift = false}) async {
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    if (shift) await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(k);
    if (shift) await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
    await t.pump();
  }

  testWidgets('Ctrl Shift S sends the selected clip and says what happened', (t) async {
    await pump(t);
    model.select(c);
    await chord(t, LogicalKeyboardKey.keyS, shift: true);
    expect((sent.single, model.toast?.text), ((c, null), 'Sent to Pixel 8'));
    result = (_) => const Queued('Pixel 8');
    await chord(t, LogicalKeyboardKey.keyS, shift: true);
    expect(model.toast?.text, 'Queued for Pixel 8 · it’s offline');
    result = (_) => const Refused('No phone paired');
    await chord(t, LogicalKeyboardKey.keyS, shift: true);
    expect((model.toast?.text, model.toast?.action), ('No phone paired', 'Pair'));
    model.toast!.onAction!();
    expect(paired, 1);
    result = (id) => id == secret ? const Refused('Hidden clips never sync to your phone') : const Sent('Pixel 8');
    model.select(secret);
    await chord(t, LogicalKeyboardKey.keyS, shift: true);
    expect(model.toast?.text, 'Hidden clips never sync to your phone');
    await finish(t);
  }, variant: linux);

  testWidgets('the hover bar and the stage name the phone; images say up to 10 MB; secrets get none', (t) async {
    await pump(t);
    final o = on();
    ClipSummary s(int id) => db.summaryOf(id)!;
    expect(cardActions(model, o, s(a)).sendLabel, 'Send to Pixel 8');
    expect(cardActions(model, o, s(image)).sendLabel, 'Send to Pixel 8 · up to 10 MB');
    expect(stageActions(model, o, s(a)).send?.label, 'Send to Pixel 8');
    expect(cardActions(model, o, s(secret)).onSend, isNull);
    expect(stageActions(model, o, s(secret)).send, isNull);
    await finish(t);
  }, variant: linux);

  testWidgets('the menu: one phone, one row; two, a row each, and choosing sends to it (P11-14)', (t) async {
    await pump(t);
    openClipMenu(model, a, const Offset(100, 100));
    await t.pump();
    expect(inMenu('Send to Pixel 8'), findsOneWidget);
    model.closeOverlay();
    phones = [(deviceId: 'p1', name: 'Pixel 8', connected: true), (deviceId: 'p2', name: 'Tab', connected: false)];
    await pump(t);
    openClipMenu(model, a, const Offset(100, 100));
    await t.pump();
    expect(find.text('connected'), findsOneWidget);
    expect(find.text('offline · queue'), findsOneWidget);
    await t.tap(inMenu('Send to Tab'), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(sent.last, (a, 'p2'));
    await finish(t);
  }, variant: linux);

  testWidgets('Ctrl K: Send to each phone, Pair a phone…, Retry while clips wait', (t) async {
    caption = const CaptionOffline('Pixel 8', waiting: 2);
    await pump(t);
    model.select(a);
    await chord(t, LogicalKeyboardKey.keyK);
    Finder inPalette(String text) => find.descendant(of: find.byType(PaletteView), matching: find.text(text));
    expect(inPalette('Send to Pixel 8'), findsOneWidget);
    expect(inPalette('Pair a phone…'), findsOneWidget);
    expect(inPalette('Retry sending to Pixel 8'), findsOneWidget);
    await finish(t);
  }, variant: linux);

  testWidgets('multi-select: the chosen clips that may sync, then "Sent 3 of 4" (P04-15)', (t) async {
    await pump(t);
    for (final id in [a, b, c, secret]) {
      model.toggleChosen(id);
    }
    await t.pump();
    expect(find.text('Send to phone'), findsOneWidget); // the multi footer
    await chord(t, LogicalKeyboardKey.keyS, shift: true);
    expect(sent.map((s) => s.$1).toSet(), {a, b, c});
    expect(model.toast?.text, 'Sent 3 of 4 to Pixel 8');
    // What waits isn't called sent (M5 review M6).
    result = (id) => id == a ? const Queued('Pixel 8') : const Sent('Pixel 8');
    await chord(t, LogicalKeyboardKey.keyS, shift: true);
    expect(model.toast?.text, 'Sent 2 of 4 to Pixel 8 · 1 will go when it connects');
    result = (_) => const Queued('Pixel 8');
    await chord(t, LogicalKeyboardKey.keyS, shift: true);
    expect(model.toast?.text, '3 of 4 will go when Pixel 8 connects');
    await finish(t);
  }, variant: linux);

  testWidgets("Spotlight's Phone row: what's known about the clip", (t) async {
    store.update((s) => s.copyWith(layout: 'spotlight'));
    final now = DateTime.now().millisecondsSinceEpoch;
    final cases = <(int, Delivery?, String)>[
      (a, const Sending('Pixel 8'), 'Sending to Pixel 8…'),
      (a, SentTo('Pixel 8', now - 2000), 'Sent to Pixel 8 · just now'),
      (a, const WaitingFor('Pixel 8'), 'Not delivered · Pixel 8 offline · will retry'),
      (a, const NotDelivered('Pixel 8', 'Pixel 8 isn’t responding · will retry'), 'Not delivered · Pixel 8 isn’t responding · will retry'),
      (secret, null, 'Never syncs · hidden clip'),
      (a, const TooBigToAutoSync(), 'Not synced · over 4 KB · Ctrl Shift S sends it'),
    ];
    for (final (id, d, text) in cases) {
      deliveries = {id: ?d};
      await pump(t);
      model.select(id);
      await t.pump();
      expect(find.text(text), findsOneWidget, reason: text);
    }
    deliveries = {};
    await pump(t);
    model.select(a);
    await t.pump();
    expect(find.byKey(const ValueKey('phone-row')), findsNothing);
    await finish(t);
  }, variant: linux);
}
