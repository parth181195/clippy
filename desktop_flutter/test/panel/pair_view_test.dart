import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/data/settings.dart';
import 'package:clippy_desktop/data/settings_store.dart';
import 'package:clippy_desktop/panel/pair_view.dart';
import 'package:clippy_desktop/panel/panel_model.dart';
import 'package:clippy_desktop/panel/panel_view.dart';
import 'package:clippy_desktop/sync/sync_service.dart';
import 'package:clippy_desktop/ui/qr_view.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr/qr.dart';

import '../sync/support.dart';

void main() {
  late Directory tmp;
  late ClippyDb db;
  late PanelModel model;
  late SettingsStore store;
  late SyncService svc;
  final linux = TargetPlatformVariant.only(TargetPlatform.linux);
  var skew = 0;

  SyncService make({String? host = '127.0.0.1', Future<String?> Function()? lan}) => SyncService(
      db: db, settings: () => const Settings(), version: '0.5.0', advertiser: NoAds.new,
      bindAddress: InternetAddress.loopbackIPv4, port: 0, hostOverride: host, lanAddress: lan,
      nowMs: () => DateTime.now().millisecondsSinceEpoch - skew);

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-pairview-');
    db = ClippyDb.open('${tmp.path}/c.db');
    model = PanelModel(db: db);
    store = SettingsStore(db);
    skew = 0;
    svc = make();
  });
  tearDown(() async {
    await svc.stop();
    model.dispose();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  Future<void> pump(WidgetTester t, {bool vertical = false}) async {
    t.view.physicalSize = vertical ? const Size(420, 1000) : const Size(1920, 420);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    if (svc.pairing.value is! Waiting) await t.runAsync(() => svc.beginPairing());
    model.openPair();
    await t.pumpWidget(MaterialApp(
      theme: clippyTheme(ClippyColors.oled()),
      home: Scaffold(
        body: vertical
            ? PairView(model: model, sync: svc, vertical: true)
            : PanelView(model: model, db: db, controller: ScrollController(), panelChord: '', settings: store, sync: svc,
                on: PanelCallbacks(paste: (_, _) {}, hide: () {}, pair: model.openPair)),
      ),
    ));
    await t.pump();
  }

  Future<void> done(WidgetTester t) => t.pumpWidget(const SizedBox()); // stops the view's tick

  Map<String, Object?> qr() => jsonDecode((svc.pairing.value! as Waiting).qrJson) as Map<String, Object?>;

  testWidgets('opening: Ctrl K and the empty state', (t) async {
    t.view.physicalSize = const Size(1920, 420);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: clippyTheme(ClippyColors.oled()),
      home: Scaffold(
          body: PanelView(model: model, db: db, controller: ScrollController(), panelChord: '', settings: store,
              on: PanelCallbacks(paste: (_, _) {}, hide: () {}, pair: model.openPair))),
    ));
    await t.pump();
    await t.tap(find.text('Pair a phone'), kind: PointerDeviceKind.mouse);
    expect(model.view, PanelScreen.pair);
    model.closePair();
    await t.pump();
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyK);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
    await t.tap(find.text('Pair a phone…'), kind: PointerDeviceKind.mouse);
    expect(model.view, PanelScreen.pair);
  }, variant: linux);

  testWidgets('waiting: the QR, three steps, the ticking countdown, the host line, no typed code', (t) async {
    await pump(t);
    final w = svc.pairing.value as Waiting;
    final view = t.widget<QrView>(find.byType(QrView));
    final want = QrImage(QrCode(payload: QrPayload.fromString(w.qrJson), errorCorrectLevel: QrErrorCorrectLevel.medium));
    expect(view.image.moduleCount, want.moduleCount);
    for (var r = 0; r < want.moduleCount; r++) {
      for (var c = 0; c < want.moduleCount; c++) {
        expect(view.image.isDark(r, c), want.isDark(r, c));
      }
    }
    expect(find.text('Point the camera at this code'), findsOneWidget);
    expect(find.textContaining(RegExp(r'Waiting for your phone · expires 0:(59|60)|1:00')), findsOneWidget);
    expect(find.text('This computer · ${w.hostName} · 127.0.0.1'), findsOneWidget);
    expect(find.textContaining(w.shortCode.substring(0, 9)), findsNothing);
    await done(t);
  }, variant: linux);

  testWidgets('expired: "That code timed out", the TCP hint; Ctrl R a new code', (t) async {
    skew = 61000; // the code was made a minute ago
    await pump(t);
    final first = qr()['qr_id'];
    expect(find.text('That code timed out'), findsOneWidget);
    expect(find.textContaining('TCP port 43117'), findsOneWidget);
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyR);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pump();
    expect(qr()['qr_id'], isNot(first));
    await done(t);
  }, variant: linux);

  testWidgets("failed: why it couldn't start", (t) async {
    svc = make(host: null, lan: () async => null);
    await t.runAsync(() => svc.beginPairing());
    model.openPair();
    t.view.physicalSize = const Size(1920, 420);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(theme: clippyTheme(ClippyColors.oled()), home: Scaffold(body: PairView(model: model, sync: svc))));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pump();
    expect(find.text('Couldn’t start pairing'), findsOneWidget);
    expect(find.text('Connect to Wi-Fi or Ethernet first'), findsOneWidget);
    await done(t);
  }, variant: linux);

  testWidgets('paired: the phone named; Enter to the list; F2 to Devices with its name editing', (t) async {
    await pump(t);
    final phone = TestPhone('phone-1');
    final psk = Uint8List.fromList(base64.decode(qr()['psk'] as String));
    await t.runAsync(() async {
      await phone.connect(svc.port, psk);
      expect(await phone.acked(phone.hello()), true);
    });
    await t.pump();
    expect(find.text('Paired with Pixel 8'), findsOneWidget);
    expect(find.text('Done ↵ · Rename F2'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.f2);
    await t.pump();
    await t.pump();
    expect((model.view, store.value.uiSettingsSection), (PanelScreen.settings, 'devices'));
    expect(find.byKey(const ValueKey('device-name')), findsOneWidget); // Devices took the request: its name is open
    await t.runAsync(() => phone.close());
    await done(t);
  }, variant: linux);

  testWidgets('Esc while waiting cancels the code; with a phone paired it says "another"; a reconnect leaves it be', (t) async {
    final phone = TestPhone('phone-1');
    final psk = Uint8List.fromList(List.filled(32, 5));
    db.savePairing(deviceId: 'phone-1', name: 'Pixel 8', pubkey: phone.keys.publicKey, psk: psk, nowMs: 1);
    await t.runAsync(() => svc.start());
    await pump(t);
    expect(find.text('Pair another phone'), findsOneWidget);
    await t.runAsync(() async {
      await phone.connect(svc.port, psk);
      expect(await phone.acked(phone.hello()), true);
    });
    await t.pump();
    expect(find.text('Pair another phone'), findsOneWidget);
    expect(svc.pairing.value, isA<Waiting>());
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    expect((model.view, svc.pairing.value), (PanelScreen.list, null));
    await t.runAsync(() => phone.close());
    await done(t);
  }, variant: linux);

  testWidgets('docked: the blocks stack', (t) async {
    await pump(t, vertical: true);
    expect(t.getRect(find.byType(QrView)).bottom, lessThan(t.getRect(find.text('Pair a phone')).top));
    await done(t);
  }, variant: linux);
}
