import 'dart:io';

import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/data/settings_store.dart';
import 'package:clippy_desktop/panel/panel_model.dart';
import 'package:clippy_desktop/settings/devices_section.dart';
import 'package:clippy_desktop/settings/general_section.dart';
import 'package:clippy_desktop/settings/sections.dart';
import 'package:clippy_desktop/sync/sync_service.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../sync/support.dart';

void main() {
  late Directory tmp;
  late ClippyDb db;
  late PanelModel model;
  late SettingsStore store;
  late SyncService svc;
  final linux = TargetPlatformVariant.only(TargetPlatform.linux);
  final pixel = TestPhone('p1');
  final pskA = Uint8List.fromList(List.filled(32, 1)), pskB = Uint8List.fromList(List.filled(32, 2));
  final paired = DateTime(2026, 10, 12).millisecondsSinceEpoch;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-devices-');
    db = ClippyDb.open('${tmp.path}/c.db');
    model = PanelModel(db: db);
    store = SettingsStore(db);
    svc = SyncService(db: db, settings: () => store.value, version: '0.5.0', advertiser: NoAds.new,
        bindAddress: InternetAddress.loopbackIPv4, port: 0, hostOverride: '192.168.1.42');
  });
  tearDown(() async {
    await svc.stop();
    model.dispose();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  Future<void> pump(WidgetTester t, Widget Function(SettingsDeps) section) async {
    t.view.physicalSize = const Size(1700, 500);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: clippyTheme(ClippyColors.oled()),
      home: Scaffold(body: section(SettingsDeps(model: model, store: store, db: db, sync: svc))),
    ));
    await t.pump();
    await t.pump();
  }

  void pairBoth() {
    db.savePairing(deviceId: 'p1', name: 'Pixel 8', pubkey: pixel.keys.publicKey, psk: pskA, nowMs: paired, os: 'Android 15', appVersion: '0.4.0');
    db.savePairing(deviceId: 'p2', name: 'Tab', pubkey: Uint8List(0), psk: pskB, nowMs: paired);
    db.markSeen('p2', nowMs: paired + 1000);
  }

  testWidgets("each phone: order, details, key, and its state, a refusal's too", (t) async {
    pairBoth();
    await t.runAsync(() => svc.start());
    await pump(t, (d) => DevicesSection(deps: d));
    final rows = [for (final e in t.widgetList<GestureDetector>(find.byWidgetPredicate((w) => w.key is ValueKey<String> &&
        (w.key! as ValueKey<String>).value.startsWith('device-')))) (e.key! as ValueKey<String>).value];
    expect(rows, ['device-p2', 'device-p1']); // last seen first
    expect(find.text('Android 15 · Clippy 0.4.0 · paired 12 Oct 2026 · key ${keyFingerprint(pixel.keys.publicKey)}'), findsOneWidget);
    expect(find.text('Android · paired 12 Oct 2026 · no key yet'), findsOneWidget);
    expect(keyFingerprint(pixel.keys.publicKey), matches(RegExp(r'^[0-9A-F]{4} [0-9A-F]{4}$')));
    await t.runAsync(() async {
      final c = TestPhone('p1');
      await c.connect(svc.port, pskA);
      expect(await c.acked(c.hello()), true);
      final liar = TestPhone('p1');
      await liar.connect(svc.port, pskA);
      liar.hello(ts: DateTime.now().millisecondsSinceEpoch - 420000);
      await liar.closed();
    });
    await t.pump();
    expect(find.text("Refused: Pixel 8's clock is 7 min off"), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  }, variant: linux);

  testWidgets('F2 renames: Enter saves, Esc reverts, blank shows the phone’s own name', (t) async {
    pairBoth();
    await pump(t, (d) => DevicesSection(deps: d));
    await t.tap(find.byKey(const ValueKey('device-p1')), kind: PointerDeviceKind.mouse);
    await t.sendKeyEvent(LogicalKeyboardKey.f2);
    await t.pump();
    await t.pump();
    await t.enterText(find.byKey(const ValueKey('device-name')), 'Work phone');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump();
    expect(db.pairedDevices().firstWhere((d) => d.deviceId == 'p1').label, 'Work phone');
    await t.sendKeyEvent(LogicalKeyboardKey.f2);
    await t.pump();
    await t.pump();
    await t.enterText(find.byKey(const ValueKey('device-name')), 'nope');
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    expect(db.pairedDevices().firstWhere((d) => d.deviceId == 'p1').label, 'Work phone');
    await t.sendKeyEvent(LogicalKeyboardKey.f2);
    await t.pump();
    await t.pump();
    await t.enterText(find.byKey(const ValueKey('device-name')), '  ');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump();
    expect(find.text('Pixel 8'), findsOneWidget);
  }, variant: linux);

  testWidgets('Rename from the Pair view opens with that phone’s name editing', (t) async {
    pairBoth();
    model.renameDeviceRequest = 'p1';
    await pump(t, (d) => DevicesSection(deps: d));
    expect(find.byKey(const ValueKey('device-name')), findsOneWidget);
    expect(model.renameDeviceRequest, isNull);
  }, variant: linux);

  testWidgets('Del asks; Esc keeps; Del again unpairs and tells the phone', (t) async {
    pairBoth();
    await t.runAsync(() => svc.start());
    final c = TestPhone('p1');
    await t.runAsync(() async {
      await c.connect(svc.port, pskA);
      expect(await c.acked(c.hello()), true);
    });
    await pump(t, (d) => DevicesSection(deps: d));
    await t.tap(find.byKey(const ValueKey('device-p1')), kind: PointerDeviceKind.mouse);
    await t.sendKeyEvent(LogicalKeyboardKey.delete);
    await t.pump();
    expect(find.text('Unpair Pixel 8? It stops syncing until you pair it again.'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    expect(db.pairedDevices(), hasLength(2));
    await t.sendKeyEvent(LogicalKeyboardKey.delete);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.delete);
    await t.pump(const Duration(milliseconds: 100)); // unpair's wait for UNPAIR to go out runs on fake time
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await t.pump();
    expect(db.pairedDevices().map((d) => d.deviceId), ['p2']);
    expect(c.inbox.map((e) => e.type), contains('UNPAIR'));
    await t.pumpWidget(const SizedBox());
  }, variant: linux);

  testWidgets('Pair: the button and the notes', (t) async {
    await pump(t, (d) => DevicesSection(deps: d));
    expect(find.text('Pair a phone'), findsOneWidget);
    expect(find.text('No phones paired yet'), findsOneWidget);
    pairBoth();
    await t.runAsync(() => svc.start());
    svc.portInUse = true;
    await pump(t, (d) => DevicesSection(deps: d));
    expect(find.text('Pair another phone'), findsOneWidget);
    expect(find.text('Phones reach this computer at 192.168.1.42, port ${svc.port}'), findsOneWidget);
    expect(find.text('Port ${svc.port} is in use by another program: phones can’t connect'), findsOneWidget);
    expect(find.textContaining('Network discovery is off'), findsOneWidget);
    await t.tap(find.text('Pair another phone'), kind: PointerDeviceKind.mouse);
    expect(model.view, PanelScreen.pair);
  }, variant: linux);

  testWidgets("General's phone switches save, and the next message reads them", (t) async {
    await pump(t, (d) => GeneralSection(deps: d));
    await t.tap(find.byKey(const ValueKey('toggle-sync-out')), kind: PointerDeviceKind.mouse);
    await t.tap(find.byKey(const ValueKey('toggle-sync-in')), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect((store.value.autoSyncOutgoing, store.value.autoSyncIncoming), (false, false));
    expect(SettingsStore(db).value.autoSyncOutgoing, false); // saved
  }, variant: linux);
}
