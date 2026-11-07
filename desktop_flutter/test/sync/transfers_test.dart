import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' show Brightness;

import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/data/settings.dart';
import 'package:clippy_desktop/sync/delivery.dart';
import 'package:clippy_desktop/sync/envelope.dart';
import 'package:clippy_desktop/sync/sync_service.dart';
import 'package:clippy_desktop/sync/transfers.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  late Directory tmp;
  late ClippyDb db;
  late SyncService svc;
  var settings = const Settings();
  final a = TestPhone('phone-a'), b = TestPhone('phone-b', name: 'Tab');
  final pskA = Uint8List.fromList(List.filled(32, 1)), pskB = Uint8List.fromList(List.filled(32, 2));
  final rnd = Random(3);
  final thumbs = <int>[];

  Uint8List bytes(int n) => Uint8List.fromList(List.generate(n, (_) => rnd.nextInt(256)));
  int clip(Uint8List content, {ContentType type = ContentType.image, String preview = 'Image 10×10', String mime = 'image/png'}) =>
      db.insertClip(type: type, content: content, mime: mime, preview: preview, nowMs: DateTime.now().millisecondsSinceEpoch).id;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('clippy-transfers-');
    db = ClippyDb.open('${tmp.path}/c.db');
    settings = const Settings();
    thumbs.clear();
    db.savePairing(deviceId: 'phone-a', name: 'Pixel 8', pubkey: a.keys.publicKey, psk: pskA, nowMs: 1);
    db.savePairing(deviceId: 'phone-b', name: 'Tab', pubkey: b.keys.publicKey, psk: pskB, nowMs: 1);
    svc = SyncService(db: db, settings: () => settings, version: '0.5.0', advertiser: NoAds.new,
        bindAddress: InternetAddress.loopbackIPv4, port: 0, brightness: () => Brightness.dark,
        transferAnswerWithin: const Duration(milliseconds: 400), cutThumbnail: (png) async {
          thumbs.add(png.length);
          return Uint8List.fromList([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, ...List.filled(16, 0)]);
        });
    await svc.start();
  });
  tearDown(() async {
    await svc.stop();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  Future<TestPhone> online(TestPhone p, Uint8List psk) async {
    final c = TestPhone(p.id, name: p.name);
    await c.connect(svc.port, psk);
    expect(await c.acked(c.hello()), true);
    return c;
  }

  Iterable<Envelope> of(TestPhone c, String type) => c.inbox.where((e) => e.type == type);
  Transfer row(String id) => svc.transfers.byId(id)!;

  test("out: the offer as v0.4.2 makes it, chunks after ACCEPT, DONE; only the chosen phone", () async {
    final c = await online(a, pskA), d = await online(b, pskB);
    final png = bytes(100 * 1024);
    final r = await svc.send(clip(png), deviceId: 'phone-a') as Transferring;
    await until(() => of(c, 'FILE_OFFER').isNotEmpty);
    final o = of(c, 'FILE_OFFER').single.payload;
    expect(o['transfer_id'], matches(RegExp(r'^[0-9a-f]+-[0-9a-f]{12}$')));
    expect((o['name'], o['kind'], o['size'], o['chunk_count'], o['chunk_size'], o['hash']),
        ('clip-${r.transferId}.png', 'image', png.length, 4, 32768, sha256.convert(png).toString()));
    c.send('file_transfer', 'FILE_ACCEPT', {'transfer_id': r.transferId, 'start_chunk': 1});
    await until(() => of(c, 'FILE_DONE').isNotEmpty);
    final chunks = [for (final e in of(c, 'FILE_CHUNK')) e.payload];
    expect([for (final p in chunks) p['chunk_index']], [1, 2, 3]);
    expect(of(c, 'FILE_DONE').single.payload, {'transfer_id': r.transferId, 'ok': true});
    expect(base64.decode(chunks.first['data'] as String), png.sublist(32768, 65536));
    expect(of(d, 'FILE_OFFER'), isEmpty);
    final file = clip(bytes(10), type: ContentType.file, preview: '/home/me/Docs/report.pdf', mime: 'application/pdf');
    await svc.send(file, deviceId: 'phone-a');
    await until(() => of(c, 'FILE_OFFER').length == 2);
    expect((of(c, 'FILE_OFFER').last.payload['name'], of(c, 'FILE_OFFER').last.payload['kind']), ('report.pdf', 'file'));
  });

  test('size: one byte over 10 MB fails before any offer; exactly 10 MB is offered', () async {
    final c = await online(a, pskA);
    final over = await svc.send(clip(Uint8List(maxFileSize + 1)), deviceId: 'phone-a') as Transferring;
    expect((row(over.transferId).status, row(over.transferId).failure),
        (TransferStatus.failed, 'Too large to send. Files can be up to 10 MB.'));
    await svc.send(clip(Uint8List(maxFileSize)..[0] = 1), deviceId: 'phone-a');
    await until(() => of(c, 'FILE_OFFER').isNotEmpty);
    expect(of(c, 'FILE_OFFER').single.payload['size'], maxFileSize);
  });

  test('failures say why; Retry offers again, or queues while the phone is away', () async {
    final c = await online(a, pskA);
    final silent = await svc.send(clip(bytes(40000)), deviceId: 'phone-a') as Transferring;
    await until(() => row(silent.transferId).status == TransferStatus.failed);
    expect(row(silent.transferId).failure, "Pixel 8 didn't answer");
    final big = await svc.send(clip(bytes(40001)), deviceId: 'phone-a') as Transferring;
    await until(() => of(c, 'FILE_OFFER').length == 2);
    c.send('file_transfer', 'FILE_CANCEL', {'transfer_id': big.transferId, 'reason': 'too_large'});
    await until(() => row(big.transferId).status == TransferStatus.failed);
    expect(row(big.transferId).failure, 'Too large for the phone. Files can be up to 10 MB.');
    final other = await svc.send(clip(bytes(40002)), deviceId: 'phone-a') as Transferring;
    await until(() => of(c, 'FILE_OFFER').length == 3);
    c.send('file_transfer', 'FILE_CANCEL', {'transfer_id': other.transferId, 'reason': 'user_cancelled'});
    await until(() => row(other.transferId).status == TransferStatus.failed);
    expect(row(other.transferId).failure, 'Cancelled on Pixel 8');
    final retried = svc.transfers.rows.length;
    await svc.transfers.retry(silent.transferId);
    await until(() => of(c, 'FILE_OFFER').length == 4);
    expect(of(c, 'FILE_OFFER').length, 4);
    expect(svc.transfers.rows.length, retried); // the failed row became the new one
    final midClip = clip(bytes(40003));
    final mid = await svc.send(midClip, deviceId: 'phone-a') as Transferring;
    await until(() => of(c, 'FILE_OFFER').length == 5);
    await c.close();
    // Its phone went mid-way: back in the outbox, the row gone (M5 review M3).
    await until(() => svc.transfers.byId(mid.transferId) == null);
    expect(svc.transfers.byId(mid.transferId), isNull);
    // Both still moving go back: mid, and the retry still awaiting an answer.
    expect(db.outboxFor('phone-a').map((e) => e.clipId), contains(midClip));
    expect(db.outboxCount('phone-a'), 2);
    expect(svc.deliveryOf(midClip), isA<WaitingFor>());
  });

  test('in: chunks in any order become an image clip from that phone, with a thumbnail; stored with Accept off', () async {
    settings = const Settings(autoSyncIncoming: false);
    final c = await online(a, pskA);
    final png = bytes(70000);
    const id = '18c0ffee000-abcdefabcdef';
    c.send('file_transfer', 'FILE_OFFER', {'transfer_id': id, 'name': '../../shots/clip-x.png', 'mime': 'image/png',
        'kind': 'image', 'size': png.length, 'hash': sha256.convert(png).toString(), 'chunk_count': 3, 'chunk_size': 32768});
    await until(() => of(c, 'FILE_ACCEPT').isNotEmpty);
    expect(of(c, 'FILE_ACCEPT').single.payload, {'transfer_id': id, 'start_chunk': 0});
    for (final i in [2, 0, 1]) {
      c.send('file_transfer', 'FILE_CHUNK', {'transfer_id': id, 'chunk_index': i,
          'data': base64.encode(png.sublist(i * 32768, min((i + 1) * 32768, png.length)))});
    }
    c.send('file_transfer', 'FILE_DONE', {'transfer_id': id, 'ok': true});
    await until(() => db.queryClips(const ClipQuery()).any((x) => x.preview == 'clip-x.png'));
    final s = db.queryClips(const ClipQuery()).firstWhere((x) => x.preview == 'clip-x.png');
    expect((s.type, s.sourceApp, s.sourceDeviceName, s.hasThumbnail, thumbs.single), (ContentType.image, 'from Pixel 8', 'Pixel 8', true, png.length));
    expect(db.syncContent(s.id)!.content, png);
  });

  test('hostile offers are refused with a reason (Review Focus 5)', () async {
    final c = await online(a, pskA);
    Map<String, Object?> offer(String id, {int size = 1000, int count = 1, String kind = 'image'}) =>
        {'transfer_id': id, 'name': 'x.png', 'mime': 'image/png', 'kind': kind, 'size': size, 'hash': '0' * 64,
            'chunk_count': count, 'chunk_size': 32768};
    c.send('file_transfer', 'FILE_OFFER', offer('t1', size: 11 * 1024 * 1024, count: 352));
    c.send('file_transfer', 'FILE_OFFER', offer('t2', count: 5));
    c.send('file_transfer', 'FILE_OFFER', offer('t3', kind: 'video'));
    await until(() => of(c, 'FILE_CANCEL').length == 3);
    expect(of(c, 'FILE_CANCEL').first.payload, {'transfer_id': 't1', 'reason': 'too_large'});
    expect(row('t1').failure, 'Pixel 8 tried to send a file over 10 MB');
    expect((row('t2').status, row('t3').status), (TransferStatus.failed, TransferStatus.failed));
    c.send('file_transfer', 'FILE_OFFER', offer('t4'));
    await until(() => of(c, 'FILE_ACCEPT').isNotEmpty);
    c.send('file_transfer', 'FILE_CHUNK', {'transfer_id': 't4', 'chunk_index': 7, 'data': base64.encode(Uint8List(1000))});
    await until(() => row('t4').status == TransferStatus.failed);
    final png = bytes(1000);
    c.send('file_transfer', 'FILE_OFFER', {...offer('t5'), 'hash': sha256.convert(utf8.encode('no')).toString()});
    await until(() => of(c, 'FILE_ACCEPT').length == 2);
    c.send('file_transfer', 'FILE_CHUNK', {'transfer_id': 't5', 'chunk_index': 0, 'data': base64.encode(png)});
    c.send('file_transfer', 'FILE_DONE', {'transfer_id': 't5', 'ok': true});
    await until(() => row('t5').status == TransferStatus.failed);
    expect(row('t5').failure, 'It arrived damaged');
    expect(db.queryClips(const ClipQuery()).where((x) => x.preview == 'x.png'), isEmpty);
    c.send('file_transfer', 'FILE_OFFER', {...offer('t6'), 'hash': sha256.convert(png).toString()});
    await until(() => svc.transfers.byId('t6')?.status == TransferStatus.failed, within: const Duration(seconds: 2));
    expect(row('t6').failure, 'Pixel 8 stopped sending');
  });

  test('cancel tells the phone and the row goes; a 5th send waits for a slot; done rows go after 1.5 s', () async {
    final c = await online(a, pskA);
    await svc.stop();
    svc = SyncService(db: db, settings: () => settings, version: '0.5.0', advertiser: NoAds.new,
        bindAddress: InternetAddress.loopbackIPv4, port: 0, brightness: () => Brightness.dark);
    await svc.start();
    final c2 = await online(a, pskA);
    final ids = [for (var i = 0; i < 5; i++) ((await svc.send(clip(bytes(70000 + i)), deviceId: 'phone-a')) as Transferring).transferId];
    expect([for (final id in ids) row(id).status], [...List.filled(4, TransferStatus.running), TransferStatus.waiting]);
    svc.transfers.cancel(ids.first);
    await until(() => of(c2, 'FILE_CANCEL').isNotEmpty);
    expect(of(c2, 'FILE_CANCEL').single.payload, {'transfer_id': ids.first, 'reason': 'user_cancelled'});
    expect(svc.transfers.byId(ids.first), isNull);
    expect(row(ids.last).status, TransferStatus.running); // the slot went to the waiting one
    c2.send('file_transfer', 'FILE_ACCEPT', {'transfer_id': ids[1], 'start_chunk': 0});
    await until(() => row(ids[1]).status == TransferStatus.done);
    expect(row(ids[1]).bytesPerSecond, isNotNull);
    expect(row(ids[1]).eta, isNotNull);
    await Future<void>.delayed(const Duration(milliseconds: 1600));
    expect(svc.transfers.byId(ids[1]), isNull);
    expect(c.isClosed, true);
  });

  // M5 final review I4: one repeated id used to break the pane until restart.
  test('the same offer id twice: the second is refused, the first untouched; x leaves the pane working', () async {
    final c = await online(a, pskA);
    final offer = {'transfer_id': 'abc-0123456789ab', 'name': 'a.bin', 'mime': 'application/octet-stream', 'kind': 'file',
      'size': 10, 'hash': '0' * 64, 'chunk_count': 1, 'chunk_size': 32768};
    c.send('file_transfer', 'FILE_OFFER', offer);
    c.send('file_transfer', 'FILE_OFFER', offer);
    await until(() => of(c, 'FILE_CANCEL').isNotEmpty);
    expect(of(c, 'FILE_CANCEL').single.payload, {'transfer_id': 'abc-0123456789ab', 'reason': 'invalid'});
    expect((svc.transfers.rows.length, row('abc-0123456789ab').status), (1, TransferStatus.running));
    svc.transfers.cancel('abc-0123456789ab');
    expect(svc.transfers.rows, isEmpty);
    await svc.send(clip(bytes(50)), deviceId: 'phone-a');
    await until(() => of(c, 'FILE_OFFER').isNotEmpty);
    expect(svc.transfers.rows, hasLength(1));
  });

  test('two sends of the same file at once get their own ids', () async {
    await online(a, pskA);
    await online(b, pskB);
    final id = clip(bytes(64));
    final x = await svc.send(id, deviceId: 'phone-a') as Transferring, y = await svc.send(id, deviceId: 'phone-b') as Transferring;
    expect(x.transferId, isNot(y.transferId));
    expect(svc.transfers.rows, hasLength(2));
  });

  // I5: a multi-send of 20 photos held every byte while 16 waited.
  test('a waiting send holds no bytes until it is offered', () async {
    final c = await online(a, pskA);
    final ids = [for (var i = 0; i < 6; i++) (await svc.send(clip(bytes(30000 + i)), deviceId: 'phone-a') as Transferring).transferId];
    await until(() => of(c, 'FILE_OFFER').length == 4);
    expect([for (final id in ids) row(id).status], [...List.filled(4, TransferStatus.running), TransferStatus.waiting, TransferStatus.waiting]);
    expect([for (final id in ids) row(id).holdsContent], [true, true, true, true, false, false]);
    expect(row(ids[5]).size, 30005); // from the row, before any read
  });

  // M3: Call 7's "files go back to the outbox" when the phone goes mid-way.
  test('a file whose phone went is offered again when it comes back', () async {
    final c = await online(a, pskA);
    final png = bytes(40000);
    await svc.send(clip(png), deviceId: 'phone-a');
    await until(() => of(c, 'FILE_OFFER').isNotEmpty);
    await c.close();
    await until(() => db.outboxCount('phone-a') == 1);
    final back = await online(a, pskA);
    await until(() => of(back, 'FILE_OFFER').isNotEmpty);
    expect(of(back, 'FILE_OFFER').single.payload['hash'], sha256.convert(png).toString());
    expect(db.outboxCount('phone-a'), 0);
  });
}
