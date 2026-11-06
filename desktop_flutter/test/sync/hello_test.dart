import 'dart:io';
import 'dart:typed_data';

import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/data/settings.dart';
import 'package:clippy_desktop/sync/sync_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'support.dart';

void main() {
  late Directory tmp;
  late ClippyDb db;
  late SyncService svc;
  late int clock;
  final phone = TestPhone('phone-1');
  final psk = Uint8List.fromList(List.filled(32, 9));

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('clippy-hello-');
    db = ClippyDb.open('${tmp.path}/c.db');
    clock = DateTime.now().millisecondsSinceEpoch;
    db.savePairing(deviceId: 'phone-1', name: 'Pixel 8', pubkey: phone.keys.publicKey, psk: psk, nowMs: 1, os: 'Android 15');
    svc = SyncService(
        db: db,
        settings: () => const Settings(),
        version: '0.5.0',
        advertiser: NoAds.new,
        bindAddress: InternetAddress.loopbackIPv4,
        port: 0,
        nowMs: () => clock);
    await svc.start();
  });
  tearDown(() async {
    await svc.stop();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  Future<TestPhone> connect([TestPhone? p, Uint8List? key]) async {
    final c = p ?? TestPhone(phone.id);
    await c.connect(svc.port, key ?? psk);
    return c;
  }

  String? problem(String id) => svc.phones().where((s) => s.device.deviceId == id).firstOrNull?.problem;

  test('a valid signature: ACK, and last_seen moves', () async {
    final c = await connect();
    expect(await c.acked(c.hello(ts: clock)), true);
    expect(db.pairedDevices().single.lastSeen, clock);
    expect(svc.phones().single.connected, true);
  });

  test("refusals close the socket and say why (Review Focus 4)", () async {
    var c = await connect();
    expect(await c.acked(c.hello(kind: 'badsig', ts: clock)), false);
    expect(await c.closed(), 1008);
    expect(problem('phone-1'), "Refused: the phone's key doesn't match. Pair it again.");
    for (final (skew, min) in [(301000, 5), (420000, 7)]) {
      c = await connect();
      expect(await c.acked(c.hello(ts: clock - skew)), false);
      expect(await c.closed(), 1008);
      expect(problem('phone-1'), "Refused: Pixel 8's clock is $min min off");
    }
    c = await connect();
    expect(await c.acked(c.hello(kind: 'nosig', ts: clock)), false);
    expect(await c.closed(), 1008);
    c = await connect();
    expect(await c.acked(c.hello(ts: clock)), true);
    expect(problem('phone-1'), isNull); // a good HELLO clears it
  });

  test("a HELLO naming another paired phone's id is refused; its row is untouched", () async {
    final other = TestPhone('phone-2', name: 'Tab');
    db.savePairing(deviceId: 'phone-2', name: 'Tab', pubkey: other.keys.publicKey, psk: Uint8List.fromList(List.filled(32, 2)), nowMs: 1);
    final c = await connect();
    expect(await c.acked(c.hello(ts: clock, as: 'phone-2')), false);
    expect(await c.closed(), 1008);
    final stranger = await connect(TestPhone('stranger'));
    expect(await stranger.acked(stranger.hello(ts: clock)), false); // phone-1's key, another id: no heal
    expect(db.pairedDevices().map((d) => d.deviceId), unorderedEquals(['phone-1', 'phone-2']));
  });

  test("a legacy keyless row heals to the HELLO's id and keeps its key from then on; revoked is refused", () async {
    final legacyKey = Uint8List.fromList(List.filled(32, 7));
    final raw = sqlite3.open('${tmp.path}/c.db');
    raw.execute("INSERT INTO paired_devices(device_id, name, pubkey, psk, paired_at) VALUES ('clippy-phone', 'Old', ?, ?, 1)",
        [Uint8List(0), legacyKey]);
    final upgraded = TestPhone('phone-9', name: 'Old');
    final c = await connect(upgraded, legacyKey);
    expect(await c.acked(c.hello(ts: clock)), true);
    final healed = db.pairedDevices().firstWhere((d) => d.psk.first == 7);
    expect(healed.deviceId, 'phone-9');
    expect(healed.pubkey, upgraded.keys.publicKey);
    raw.execute("UPDATE paired_devices SET is_revoked = 1 WHERE device_id = 'phone-1'");
    raw.close();
    final r = await connect();
    r.hello(ts: clock);
    expect(await r.closed(), 1008); // its key opens nothing now
  });

  test("0.3.1's HELLO keeps device_os", () async {
    final c = await connect();
    expect(await c.acked(c.hello(kind: '031', ts: clock)), true);
    expect(db.pairedDevices().single.os, 'Android 15');
  });
}
