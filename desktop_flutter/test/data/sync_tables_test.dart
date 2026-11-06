import 'dart:io';
import 'dart:typed_data';

import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory tmp;
  late ClippyDb db;
  late Database raw; // v0.4.2's own statements, on the same file
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-sync-tables-');
    db = ClippyDb.open('${tmp.path}/c.db');
    raw = sqlite3.open('${tmp.path}/c.db')..execute('PRAGMA foreign_keys = ON');
  });
  tearDown(() {
    raw.close();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  Uint8List b(int n, int v) => Uint8List.fromList(List.filled(n, v));

  void v042Pair(String id, String name, {Uint8List? pubkey, int lastSeen = 0, int primary = 0, int revoked = 0}) {
    raw.execute(
        'INSERT OR REPLACE INTO paired_devices(device_id, name, pubkey, psk, paired_at, last_seen, primary_device, is_revoked) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
        [id, name, pubkey ?? Uint8List(0), b(32, 7), 1000, lastSeen, primary, revoked]);
  }

  test("v0.4.2's rows read back in its order; revoked ones are hidden", () {
    v042Pair('clippy-phone', 'Legacy', lastSeen: 50); // a legacy row: no pubkey
    v042Pair('p-old', 'Old', pubkey: b(32, 1), lastSeen: 10);
    v042Pair('p-new', 'New', pubkey: b(32, 2), lastSeen: 90);
    v042Pair('p-primary', 'Primary', pubkey: b(32, 3), lastSeen: 1, primary: 1);
    v042Pair('p-gone', 'Gone', pubkey: b(32, 4), lastSeen: 99, revoked: 1);
    final l = db.pairedDevices();
    expect([for (final d in l) d.deviceId], ['p-primary', 'p-new', 'clippy-phone', 'p-old']);
    expect((l[2].pubkey.length, l[2].psk.length, l[2].label), (0, 32, 'Legacy'));
  });

  test('savePairing keeps the label; markSeen keeps os when given none; heal refuses a taken id', () {
    db.savePairing(deviceId: 'p1', name: 'Pixel 8', pubkey: b(32, 1), psk: b(32, 2), nowMs: 5, os: 'Android 15', appVersion: '0.4.0');
    db.renameDevice('p1', '  Work phone ');
    db.savePairing(deviceId: 'p1', name: 'Pixel 8', pubkey: b(32, 9), psk: b(32, 8), nowMs: 6);
    var d = db.pairedDevices().single;
    expect((d.label, d.os, d.appVersion, d.pubkey.first, d.psk.first, d.pairedAt), ('Work phone', 'Android 15', '0.4.0', 9, 8, 6));
    db.markSeen('p1', nowMs: 77, os: 'A' * 80);
    db.markSeen('p1', nowMs: 78);
    d = db.pairedDevices().single;
    expect((d.lastSeen, d.os!.length), (78, 60));
    db.renameDevice('p1', ' ');
    expect(db.pairedDevices().single.label, 'Pixel 8');
    db.savePairing(deviceId: 'p2', name: 'Tab', pubkey: b(32, 3), psk: b(32, 4), nowMs: 7);
    expect(db.healDeviceId('p1', 'p2'), false);
    expect(db.healDeviceId('p1', 'p3'), true);
    expect(db.pairedDevices().map((d) => d.deviceId), containsAll(['p2', 'p3']));
  });

  test("the desktop's identity: v0.4.2's row unchanged, or one made in its format, once", () {
    final made = db.deviceIdentity();
    expect(made.deviceId, matches(RegExp(r'^clippy-desktop-[0-9a-f]{16}$')));
    expect((made.publicKey.length, made.secretKey.length), (32, 64));
    expect(db.deviceIdentity().deviceId, made.deviceId);
    raw.execute("DELETE FROM device_identity");
    raw.execute("INSERT INTO device_identity(k, device_id, public_key, private_key, created_at) VALUES ('self', ?, ?, ?, 1)",
        ['clippy-desktop-00112233aabbccdd', b(32, 5), b(64, 6)]);
    final v042 = db.deviceIdentity();
    expect((v042.deviceId, v042.publicKey.first, v042.secretKey.length), ('clippy-desktop-00112233aabbccdd', 5, 64));
  });

  test('the outbox: FIFO, one row per phone and clip, 24 h purge, a deleted clip leaves NULL', () {
    final a = db.insertClip(type: ContentType.text, content: Uint8List.fromList('a'.codeUnits), mime: 'text/plain', preview: 'a', nowMs: 1).id;
    final c = db.insertClip(type: ContentType.text, content: Uint8List.fromList('c'.codeUnits), mime: 'text/plain', preview: 'c', nowMs: 2).id;
    const day = 24 * 60 * 60 * 1000;
    expect(db.enqueueResend('p1', c, nowMs: day + 5), true);
    expect(db.enqueueResend('p1', a, nowMs: day + 6, createdAt: day + 1), true); // a requeued send keeps its place
    expect(db.enqueueResend('p1', a, nowMs: day + 7), false);
    expect([for (final e in db.outboxFor('p1')) e.clipId], [a, c]);
    db.bumpOutbox(db.outboxFor('p1').first.id, 'gone');
    expect((db.outboxFor('p1').first.attempts, db.outboxFor('p1').first.lastError), (1, 'gone'));
    raw.execute('DELETE FROM clips WHERE id = ?', [c]);
    expect(db.outboxFor('p1').last.clipId, isNull);
    db.enqueueResend('p2', a, nowMs: 0);
    expect(db.purgeOutbox(day + 10), 1);
    expect((db.outboxCount('p1'), db.outboxCount('p2')), (2, 0));
  });
}
