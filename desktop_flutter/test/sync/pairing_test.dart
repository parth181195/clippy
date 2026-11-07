import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/data/settings.dart';
import 'package:clippy_desktop/sync/sync_service.dart';
import 'package:clippy_desktop/panel/sync_caption.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  late Directory tmp;
  late ClippyDb db;
  late SyncService svc;
  var clock = 1735000000000;

  SyncService make(
          {int port = 0,
          String? host = '127.0.0.1',
          Future<String?> Function()? lan,
          Duration codeLife = const Duration(seconds: 60),
          Duration portRetry = const Duration(seconds: 30)}) =>
      SyncService(
      db: db,
      settings: () => const Settings(),
      version: '0.5.0',
      advertiser: NoAds.new,
      bindAddress: InternetAddress.loopbackIPv4,
      port: port,
      hostOverride: host,
      lanAddress: lan,
      codeLife: codeLife,
      portRetry: portRetry,
      nowMs: () => clock);

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-pairing-');
    db = ClippyDb.open('${tmp.path}/c.db');
    clock = DateTime.now().millisecondsSinceEpoch;
    svc = make();
  });
  tearDown(() async {
    await svc.stop();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  Map<String, Object?> qr() => jsonDecode((svc.pairing.value! as Waiting).qrJson) as Map<String, Object?>;
  Uint8List pskOf(Map<String, Object?> q) => base64.decode(q['psk'] as String);

  test('pairing: the code-keyed HELLO saves the phone and is ACKed; the code works once', () async {
    await svc.beginPairing();
    final q = qr();
    final phone = TestPhone('phone-1');
    await phone.connect(svc.port, pskOf(q));
    final hello = phone.hello();
    expect(await phone.acked(hello), true);
    final d = db.pairedDevices().single;
    expect((d.deviceId, d.name, d.os, d.appVersion), ('phone-1', 'Pixel 8', 'Android 15', '0.4.0'));
    expect(d.pubkey, phone.keys.publicKey);
    expect(d.psk, pskOf(q));
    expect(svc.pairing.value, isA<Paired>());
    final again = TestPhone('phone-2', name: 'Tab');
    await again.connect(svc.port, pskOf(q));
    final h2 = again.hello();
    expect(await again.acked(h2), false);
    expect(await again.closed(), 1008);
    expect(db.pairedDevices(), hasLength(1));
  });

  test('a code at 60 001 ms gets no ACK, and its key opens nothing', () async {
    await svc.beginPairing();
    final q = qr();
    clock += 60001;
    final phone = TestPhone('phone-1');
    await phone.connect(svc.port, pskOf(q));
    expect(await phone.acked(phone.hello()), false);
    expect(await phone.closed(), 1008);
    expect(db.pairedDevices(), isEmpty);
  });

  test('a paired phone reconnecting while a code waits is itself: key, label and the code kept (Review Focus 1)', () async {
    final phone = TestPhone('phone-1');
    final psk = Uint8List.fromList(List.filled(32, 3));
    db.savePairing(deviceId: 'phone-1', name: 'Pixel 8', pubkey: phone.keys.publicKey, psk: psk, nowMs: clock);
    db.renameDevice('phone-1', 'Work');
    await svc.start();
    await svc.beginPairing();
    await phone.connect(svc.port, psk);
    expect(await phone.acked(phone.hello()), true);
    final d = db.pairedDevices().single;
    expect(d.psk, psk);
    expect(d.label, 'Work');
    expect(svc.pairing.value, isA<Waiting>());
  });

  test("UNPAIR from a phone forgets the session's phone, whatever from says; none left stops the server", () async {
    final phone = TestPhone('phone-1');
    final psk = Uint8List.fromList(List.filled(32, 4));
    db.savePairing(deviceId: 'phone-1', name: 'Pixel 8', pubkey: phone.keys.publicKey, psk: psk, nowMs: clock);
    db.savePairing(deviceId: 'phone-2', name: 'Tab', pubkey: Uint8List(32), psk: Uint8List.fromList(List.filled(32, 5)), nowMs: clock);
    await svc.start();
    await phone.connect(svc.port, psk);
    expect(await phone.acked(phone.hello()), true);
    phone.send('core', 'UNPAIR', const {}); // stamped from phone-1, as phones do
    await until(() => db.pairedDevices().length == 1);
    expect(db.pairedDevices().single.deviceId, 'phone-2');
    expect(await phone.closed(), isNotNull);
    expect(svc.listening, true);
    await svc.unpair('phone-2');
    expect(svc.listening, false);
  });

  test('unpair() tells the phone first, then closes and forgets it; the server stops', () async {
    final phone = TestPhone('phone-1');
    final psk = Uint8List.fromList(List.filled(32, 6));
    db.savePairing(deviceId: 'phone-1', name: 'Pixel 8', pubkey: phone.keys.publicKey, psk: psk, nowMs: clock);
    await svc.start();
    await phone.connect(svc.port, psk);
    expect(await phone.acked(phone.hello()), true);
    await svc.unpair('phone-1');
    expect(phone.inbox.map((e) => e.type), contains('UNPAIR'));
    expect(await phone.closed(), isNotNull);
    expect(db.pairedDevices(), isEmpty);
    expect(svc.listening, false);
  });

  test('lifecycle: nothing binds with no phone; cancel with none paired stops it', () async {
    await svc.start();
    expect(svc.listening, false);
    await svc.beginPairing();
    expect(svc.listening, true);
    svc.cancelPairing();
    await until(() => !svc.listening);
    expect((svc.listening, svc.pairing.value), (false, null));
  });

  // M5 final review M2.
  test('Esc while a code is being made leaves no server; an expired code with nothing paired stops it', () async {
    final slow = Completer<String?>();
    final s = make(host: null, lan: () => slow.future, codeLife: const Duration(milliseconds: 200));
    addTearDown(s.stop);
    final begun = s.beginPairing();
    s.cancelPairing();
    slow.complete('127.0.0.1');
    await begun;
    expect((s.listening, s.pairing.value), (false, null));
    await s.beginPairing();
    expect(s.listening, true);
    await until(() => s.pairing.value is Expired);
    await until(() => !s.listening);
    expect(s.pairing.value, isA<Expired>());
    expect(s.listening, false);
  });

  // M4: the old Clippy still quitting after an update holds the port.
  test('a port taken at launch is tried again, and the caption says why meanwhile', () async {
    db.savePairing(deviceId: 'phone-1', name: 'Pixel 8', pubkey: Uint8List(0), psk: Uint8List(32), nowMs: 1);
    final squatter = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final s = make(port: squatter.port, portRetry: const Duration(milliseconds: 100));
    addTearDown(s.stop);
    await s.start();
    expect((s.portInUse, s.listening), (true, false));
    expect((captionFor(s, paused: false) as CaptionFailure).text,
        'Can’t reach your phone · port ${squatter.port} is in use by another program');
    expect(await s.retry(), 'Port ${squatter.port} is still in use by another program');
    await squatter.close();
    await until(() => s.listening);
    expect((s.portInUse, s.listening), (false, true));
  });

  test('start failures say why: a taken port, no address', () async {
    final squatter = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final taken = make(port: squatter.port);
    await taken.beginPairing();
    expect((taken.pairing.value as Failed).reason, 'Port ${squatter.port} is in use by another program');
    await squatter.close();
    final nowhere = make(host: null, lan: () async => null);
    await nowhere.beginPairing();
    expect((nowhere.pairing.value as Failed).reason, 'Connect to Wi-Fi or Ethernet first');
  });

  test("the QR: this desktop's identity, a new key and qr_id each time, the host name and address", () async {
    await svc.beginPairing();
    final a = qr();
    await svc.beginPairing();
    final b = qr();
    final id = db.deviceIdentity();
    expect((a['device_id'], a['pubkey']), (id.deviceId, base64.encode(id.publicKey)));
    expect((b['device_id'], a['name'], a['host'], a['port']), (id.deviceId, Platform.localHostname, '127.0.0.1', svc.port));
    expect(a['psk'], isNot(b['psk']));
    expect(a['qr_id'], isNot(b['qr_id']));
    final lan = make(host: null, lan: () async => '192.168.1.42');
    await lan.beginPairing();
    expect(jsonDecode((lan.pairing.value! as Waiting).qrJson)['host'], '192.168.1.42');
    await lan.stop();
  });
}
