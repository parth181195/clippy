import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Brightness;

import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/data/settings.dart';
import 'package:clippy_desktop/sync/delivery.dart';
import 'package:clippy_desktop/sync/server.dart';
import 'package:clippy_desktop/sync/sync_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  late Directory tmp;
  late ClippyDb db;
  late SyncService svc;
  final p = TestPhone('phone-1');
  final psk = Uint8List.fromList(List.filled(32, 8));
  var t = 1000;

  int add(String text) => db
      .insertClip(type: ContentType.text, content: Uint8List.fromList(utf8.encode(text)), mime: 'text/plain', preview: text, nowMs: t += 1)
      .id;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('clippy-delivery-');
    db = ClippyDb.open('${tmp.path}/c.db');
    db.savePairing(deviceId: 'phone-1', name: 'Pixel 8', pubkey: p.keys.publicKey, psk: psk, nowMs: 1);
    svc = SyncService(db: db, settings: () => const Settings(), version: '0.5.0', advertiser: NoAds.new,
        bindAddress: InternetAddress.loopbackIPv4, port: 0, brightness: () => Brightness.dark,
        ping: const Duration(milliseconds: 150), inFlightWindow: const Duration(seconds: 2));
    await svc.start();
  });
  tearDown(() async {
    await svc.stop();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  Future<TestPhone> online() async {
    final c = TestPhone(p.id);
    await c.connect(svc.port, psk);
    expect(await c.acked(c.hello()), true);
    return c;
  }

  PhoneStatus status() => svc.phones().single;

  test('a phone that drops off mid-send: back in the outbox, not responding, then sent once (Review Focus 2)', () async {
    final big = add('z' * 5000); // over 4 KB: no backfill carries it
    final c = await online();
    final session = svc.sessions.single;
    final createdBefore = DateTime.now().millisecondsSinceEpoch;
    expect(await svc.send(big), isA<Sent>());
    expect(svc.deliveryOf(big), isA<Sending>());
    c.pause(); // no more pongs
    await until(() => db.outboxCount('phone-1') == 1, within: const Duration(seconds: 2));
    // ignore: avoid_print
    print('closeCode after a ping timeout: ${session.closeCode} (peerClosed ${session.peerClosed})');
    final row = db.outboxFor('phone-1').single;
    expect(row.createdAt, inInclusiveRange(createdBefore, createdBefore + 500));
    expect((status().notResponding, status().waiting), (true, 1));
    expect(svc.deliveryOf(big), isA<NotDelivered>());
    final again = await online();
    await until(() => again.inbox.any((e) => e.type == 'CLIP_NEW' && e.payload['preview'] == 'z' * 280));
    await Future<void>.delayed(const Duration(milliseconds: 2200));
    expect(again.inbox.where((e) => e.type == 'CLIP_NEW' && (e.payload['preview'] as String).startsWith('zzz')).length, 1);
    expect(svc.deliveryOf(big), isA<SentTo>());
    expect((status().notResponding, db.outboxCount('phone-1')), (false, 0));
  });

  test("a clean close from the phone (it backgrounds) isn't a failure", () async {
    final x = add('w' * 5000);
    final c = await online();
    final Session session = svc.sessions.single;
    await svc.send(x);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await c.close(1000);
    await until(() => svc.sessions.isEmpty);
    // ignore: avoid_print
    print('closeCode after the phone closed: ${session.closeCode} (peerClosed ${session.peerClosed})');
    expect(session.peerClosed, true);
    expect((db.outboxCount('phone-1'), status().notResponding), (0, false));
    expect(svc.deliveryOf(x), isA<SentTo>());
  });

  test('waiting: the outbox plus what the next backfill carries, at most 50', () async {
    final c = await online();
    await c.close();
    await until(() => svc.sessions.isEmpty);
    final seen = db.pairedDevices().single.lastSeen;
    t = seen;
    for (var i = 0; i < 60; i++) {
      add('n$i');
    }
    db.enqueueResend('phone-1', add('queued'), nowMs: seen + 100);
    expect(status().waiting, 1 + 50);
  });

  test('the drain drops rows whose clip is gone or hidden; Retry drains a connected phone, or says what happens', () async {
    final gone = add('gone'), hidden = add('ghp_${'aB3dE5fG7hJ9kL1mN2pQ4rS6tU8vW0xY2zA4'}'), ok = add('k' * 5000);
    final c = await online();
    db.enqueueResend('phone-1', gone, nowMs: 1);
    db.enqueueResend('phone-1', hidden, nowMs: 2);
    db.enqueueResend('phone-1', ok, nowMs: 3);
    db.deleteClip(gone, force: true);
    expect(await svc.retry(), isNull);
    await until(() => c.inbox.any((e) => e.type == 'CLIP_NEW' && (e.payload['preview'] as String).startsWith('kkk')));
    expect(db.outboxCount('phone-1'), 0);
    expect(c.inbox.where((e) => e.type == 'CLIP_NEW' && (e.payload['preview'] as String).startsWith('ghp_')), isEmpty);
    await c.close();
    await until(() => svc.sessions.isEmpty);
    db.enqueueResend('phone-1', ok, nowMs: 4);
    expect(await svc.retry(), 'Clips go when Pixel 8 reconnects. Open Clippy on the phone.');
  });

  // M5 final review I1: the phone is back on a new socket (a Wi-Fi blip)
  // before the old one's pings time out.
  test('a quick reconnect replaces the stale session: what was in flight and new sends reach the new one', () async {
    final first = add('first in flight'), big = add('z' * 5000);
    final a = await online();
    expect(await svc.send(first), isA<Sent>());
    a.pause(); // half-open: the old socket stops answering
    final b = await online();
    await until(() => svc.sessions.where((s) => s.deviceId == 'phone-1').length == 1);
    expect(svc.sessions.where((s) => s.deviceId == 'phone-1'), hasLength(1));
    await until(() => b.inbox.any((e) => e.type == 'CLIP_NEW' && e.payload['preview'] == 'first in flight'));
    expect(b.inbox.where((e) => e.type == 'CLIP_NEW' && e.payload['preview'] == 'first in flight'), hasLength(1));
    expect(await svc.send(big), isA<Sent>());
    await until(() => b.inbox.any((e) => e.type == 'CLIP_NEW' && (e.payload['preview'] as String).startsWith('zzz')));
    await Future<void>.delayed(const Duration(milliseconds: 600)); // the old socket's close has come and gone
    expect((db.outboxCount('phone-1'), status().notResponding, status().connected), (0, false, true));
    expect(b.inbox.any((e) => e.type == 'CLIP_NEW' && (e.payload['preview'] as String).startsWith('zzz')), true);
    await b.close();
  });

  // I2: a HELLO frame recorded off the LAN, sent again on another socket.
  test('a replayed HELLO is refused, and the phone stays connected', () async {
    final c = TestPhone(p.id);
    await c.connect(svc.port, psk);
    final recorded = <String>[];
    c.tap = recorded.add;
    expect(await c.acked(c.hello()), true);
    final replay = await WebSocket.connect('ws://127.0.0.1:${svc.port}');
    final frames = <dynamic>[];
    replay.listen(frames.add, onDone: () {});
    replay.add(recorded.single);
    await replay.done.timeout(const Duration(seconds: 2), onTimeout: () => null);
    expect(replay.closeCode, 1008);
    expect(frames, isEmpty);
    expect(svc.sessions.where((s) => s.deviceId == 'phone-1'), hasLength(1));
    expect((c.isClosed, status().problem), (false, null));
    await c.close();
  });

  // I3: last seen is when the phone went, and waiting counts from there.
  test('waiting counts from when the phone went, not its last HELLO', () async {
    final c = await online();
    final hello = t = status().device.lastSeen; // captured after the HELLO, delivered live
    for (var i = 0; i < 12; i++) {
      svc.onLocalClip(add('live $i'), ContentType.text);
    }
    await until(() => c.inbox.where((e) => e.type == 'CLIP_NEW').length >= 12);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await c.close();
    await until(() => !status().connected);
    expect(status().waiting, 0);
    expect(status().device.lastSeen, greaterThan(hello + 12));
  });
}
