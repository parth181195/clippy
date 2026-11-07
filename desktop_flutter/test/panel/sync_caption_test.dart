import 'dart:io';
import 'dart:typed_data';

import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/data/settings.dart';
import 'package:clippy_desktop/panel/sync_caption.dart';
import 'package:clippy_desktop/sync/sync_service.dart';
import 'package:clippy_desktop/ui/primitives.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../sync/support.dart';

void main() {
  final linux = TargetPlatformVariant.only(TargetPlatform.linux);

  Future<void> show(WidgetTester t, SyncCaption cap,
      {VoidCallback? devices, VoidCallback? pair, VoidCallback? retry, DateTime Function()? now}) async {
    await t.pumpWidget(MaterialApp(
      theme: clippyTheme(ClippyColors.oled()),
      home: Scaffold(
          body: Center(
              child: SyncCaptionView(caption: () => cap, onDevices: devices, onPair: pair, onRetry: retry, now: now))),
    ));
  }

  DotState dot(WidgetTester t) => t.widget<StateDot>(find.byType(StateDot)).state;

  testWidgets("every state's dot, copy and link (X§3.4)", (t) async {
    final now = DateTime(2026, 11, 7, 12);
    final ms = now.millisecondsSinceEpoch;
    final cases = <(SyncCaption, DotState, String, String?)>[
      (const CaptionPaused('Pixel 8'), DotState.warn, 'Capture paused · Pixel 8 connected', null),
      (const CaptionPaused(null), DotState.warn, 'Capture paused', null),
      (const CaptionPairing(), DotState.hollow, 'Waiting for a phone to pair', null),
      (const CaptionFailure('Pixel 8 isn’t responding · 2 clips waiting'), DotState.warn, 'Pixel 8 isn’t responding · 2 clips waiting', 'Retry'),
      (const CaptionFailure('Pixel 8 was refused · its clock is 7 min off', refused: true), DotState.warn,
          'Pixel 8 was refused · its clock is 7 min off', 'Details'),
      (CaptionConnected('Pixel 8', lastMs: ms - 2000), DotState.ok, 'Pixel 8 · synced just now', null),
      (CaptionConnected('Pixel 8', others: 1, lastMs: ms - 12000), DotState.ok, 'Pixel 8 + 1 · synced 12 s ago', null),
      (CaptionOffline('Pixel 8', lastSeenMs: ms - 3 * 3600000, waiting: 3), DotState.hollow,
          'Pixel 8 offline · last seen 3 h ago · 3 clips waiting', null),
      (const CaptionNone(), DotState.hollow, 'No phone paired ·', 'Pair'),
    ];
    for (final (cap, d, text, link) in cases) {
      await show(t, cap, devices: () {}, pair: () {}, retry: () {}, now: () => now);
      expect(dot(t), d, reason: text);
      expect(find.text(text), findsOneWidget, reason: text);
      expect(find.byType(TextBtn), link == null ? findsNothing : findsOneWidget, reason: text);
      if (link != null) expect(find.text(link), findsOneWidget);
    }
  }, variant: linux);

  testWidgets('Pair opens the Pair view; Retry retries; the text opens Devices', (t) async {
    final calls = <String>[];
    await show(t, const CaptionNone(), pair: () => calls.add('pair'), devices: () => calls.add('devices'));
    await t.tap(find.text('Pair'), kind: PointerDeviceKind.mouse);
    await show(t, const CaptionFailure('x'), retry: () => calls.add('retry'), devices: () => calls.add('devices'));
    await t.tap(find.text('Retry'), kind: PointerDeviceKind.mouse);
    await t.tap(find.text('x'), kind: PointerDeviceKind.mouse);
    expect(calls, ['pair', 'retry', 'devices']);
  }, variant: linux);

  testWidgets('"synced …" re-ticks every 5 s', (t) async {
    var now = DateTime(2026, 11, 7, 12);
    final at = now.millisecondsSinceEpoch;
    await show(t, CaptionConnected('Pixel 8', lastMs: at), now: () => now);
    expect(find.text('Pixel 8 · synced just now'), findsOneWidget);
    now = now.add(const Duration(seconds: 7));
    await t.pump(const Duration(seconds: 5));
    expect(find.text('Pixel 8 · synced 7 s ago'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  }, variant: linux);

  group('captionFor', () {
    late Directory tmp;
    late ClippyDb db;
    late SyncService svc;
    setUp(() {
      tmp = Directory.systemTemp.createTempSync('clippy-caption-');
      db = ClippyDb.open('${tmp.path}/c.db');
      svc = SyncService(db: db, settings: () => const Settings(), version: '0.5.0', advertiser: NoAds.new,
          bindAddress: InternetAddress.loopbackIPv4, port: 0, hostOverride: '127.0.0.1');
    });
    tearDown(() async {
      await svc.stop();
      db.close();
      tmp.deleteSync(recursive: true);
    });

    test('none, pairing, connected, offline, paused, refused', () async {
      expect(captionFor(svc, paused: false), isA<CaptionNone>());
      await svc.beginPairing();
      expect(captionFor(svc, paused: false), isA<CaptionPairing>());
      svc.cancelPairing();
      final phone = TestPhone('phone-1');
      final psk = Uint8List.fromList(List.filled(32, 3));
      db.savePairing(deviceId: 'phone-1', name: 'Pixel 8', pubkey: phone.keys.publicKey, psk: psk, nowMs: 5);
      await svc.start();
      expect(captionFor(svc, paused: false), isA<CaptionOffline>());
      await phone.connect(svc.port, psk);
      expect(await phone.acked(phone.hello()), true);
      expect((captionFor(svc, paused: false) as CaptionConnected).name, 'Pixel 8');
      expect((captionFor(svc, paused: true) as CaptionPaused).connected, 'Pixel 8');
      final liar = TestPhone('phone-1');
      await liar.connect(svc.port, psk);
      liar.hello(ts: DateTime.now().millisecondsSinceEpoch - 420000);
      await liar.closed();
      expect((captionFor(svc, paused: false) as CaptionFailure).text, 'Pixel 8 was refused · its clock is 7 min off');
    });
  });
}
