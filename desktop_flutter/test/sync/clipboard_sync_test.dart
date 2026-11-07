import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Brightness;

import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/data/settings.dart';
import 'package:clippy_desktop/sync/clipboard_sync.dart';
import 'package:clippy_desktop/sync/delivery.dart';
import 'package:clippy_desktop/sync/envelope.dart';
import 'package:clippy_desktop/sync/frame.dart';
import 'package:clippy_desktop/sync/sync_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  late Directory tmp;
  late ClippyDb db;
  late SyncService svc;
  var settings = const Settings();
  final remote = <(int, ContentType)>[];
  final a = TestPhone('phone-a'), b = TestPhone('phone-b', name: 'Tab');
  final pskA = Uint8List.fromList(List.filled(32, 1)), pskB = Uint8List.fromList(List.filled(32, 2));
  var t = 1000;

  int add(String text, {ContentType type = ContentType.text}) => db
      .insertClip(type: type, content: Uint8List.fromList(utf8.encode(text)), mime: 'text/plain',
          preview: text.length > 280 ? text.substring(0, 280) : text, nowMs: t += 1000)
      .id;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('clippy-clipsync-');
    db = ClippyDb.open('${tmp.path}/c.db');
    settings = const Settings();
    remote.clear();
    db.savePairing(deviceId: 'phone-a', name: 'Pixel 8', pubkey: a.keys.publicKey, psk: pskA, nowMs: 1);
    db.savePairing(deviceId: 'phone-b', name: 'Tab', pubkey: b.keys.publicKey, psk: pskB, nowMs: 1);
    svc = SyncService(db: db, settings: () => settings, version: '0.5.0', advertiser: NoAds.new,
        bindAddress: InternetAddress.loopbackIPv4, port: 0, brightness: () => Brightness.dark)
      ..onRemoteClip = (id, type) => remote.add((id, type));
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

  List<String> previews(TestPhone c) => [for (final e in c.inbox) if (e.type == 'CLIP_NEW') e.payload['preview'] as String];

  test('after a HELLO: ACK, THEME, the backfill to that phone only, then its outbox; SYNC_REQUEST answers the asker', () async {
    final alpha = add('alpha');
    add('beta');
    db.enqueueResend('phone-a', alpha, nowMs: 5);
    final other = await online(b, pskB);
    final before = other.inbox.length;
    final c = await online(a, pskA);
    await until(() => previews(c).length >= 2 && db.outboxCount('phone-a') == 0);
    expect(c.inbox.map((e) => e.type).take(4), ['ACK', 'THEME', 'CLIP_NEW', 'CLIP_NEW']);
    expect(previews(c), ['alpha', 'beta']); // the backfill carried the queued send: once (v0.4.2 sent it twice)
    expect(db.outboxCount('phone-a'), 0);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(other.inbox.length, before);
    c.send('core', 'SYNC_REQUEST', const {});
    await until(() => previews(c).length == 4);
    expect(previews(c).length, 4);
    expect(other.inbox.length, before);
  });

  test('auto-sync: a capture to every phone, inlined up to 4 KB; never a secret, an image, or with it off', () async {
    final c = await online(a, pskA), d = await online(b, pskB);
    final small = add('gamma');
    svc.onLocalClip(small, ContentType.text);
    final big = add('x' * 5000);
    svc.onLocalClip(big, ContentType.text);
    await until(() => previews(c).length == 2 && previews(d).length == 2);
    final news = [for (final e in c.inbox) if (e.type == 'CLIP_NEW') e.payload];
    expect((news[0]['preview'], news[0].containsKey('content_inline')), ('gamma', true));
    expect(news[1].containsKey('content_inline'), false); // preview only above 4 KB (P11-12)
    expect(svc.deliveryOf(big), isA<TooBigToAutoSync>());
    final secret = add('ghp_${'aB3dE5fG7hJ9kL1mN2pQ4rS6tU8vW0xY2zA4'}');
    svc.onLocalClip(secret, ContentType.text);
    svc.onLocalClip(add('PNG', type: ContentType.image), ContentType.image);
    settings = const Settings(autoSyncOutgoing: false);
    svc.onLocalClip(add('delta'), ContentType.text);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(previews(c), hasLength(2));
    expect(svc.deliveryOf(secret), isA<NeverSyncs>());
  });

  test('incoming: stored from the phone once; duplicates, junk and "Accept" off are dropped', () async {
    final c = await online(a, pskA);
    Map<String, Object?> clip(String text) => {'kind': 'text', 'mime': 'text/plain', 'preview': text, 'hash': '1f',
        'content_inline': base64.encode(utf8.encode(text))};
    c.send('clipboard', 'CLIP_NEW', clip('from-phone'));
    await until(() => remote.isNotEmpty);
    final s = db.queryClips(const ClipQuery()).firstWhere((x) => x.preview == 'from-phone');
    expect((s.sourceApp, s.sourceDeviceName, remote.length), ('from Pixel 8', 'Pixel 8', 1));
    // `from` naming another phone changes nothing: it's the session's (M5 review M9).
    final e = Envelope('clipboard', 'CLIP_NEW', clip('claims to be Tab'), from: (deviceId: 'phone-b', name: 'Tab'));
    c.ws.add(sealFrame(pskA, utf8.encode(e.encode())));
    await until(() => remote.length == 2);
    final spoof = db.queryClips(const ClipQuery()).firstWhere((x) => x.preview == 'claims to be Tab');
    expect((spoof.sourceApp, spoof.sourceDeviceName), ('from Pixel 8', 'Pixel 8'));
    remote.removeLast();
    c.send('clipboard', 'CLIP_NEW', clip('from-phone'));
    c.send('clipboard', 'CLIP_NEW', {...clip('bad kind'), 'kind': 'image'});
    c.send('clipboard', 'CLIP_NEW', {...clip('no inline')}..remove('content_inline'));
    c.send('clipboard', 'CLIP_NEW', {...clip('bad b64'), 'content_inline': '!!!'});
    settings = const Settings(autoSyncIncoming: false);
    c.send('clipboard', 'CLIP_NEW', clip('accept off'));
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(remote.length, 1);
    expect(db.queryClips(const ClipQuery()).map((x) => x.preview), isNot(contains('accept off')));
  });

  test('Send: in full to one phone; queued once while away; never a hidden clip', () async {
    final c = await online(a, pskA), d = await online(b, pskB);
    final ten = add('y' * 10000);
    expect(await svc.send(ten, deviceId: 'phone-a'), isA<Sent>());
    await until(() => previews(c).isNotEmpty);
    final p = c.inbox.lastWhere((e) => e.type == 'CLIP_NEW').payload;
    expect(base64.decode(p['content_inline'] as String).length, 10000);
    expect(previews(d), isEmpty);
    await d.close();
    await until(() => svc.phones().where((x) => x.device.deviceId == 'phone-b').single.connected == false);
    expect(await svc.send(ten, deviceId: 'phone-b'), isA<Queued>());
    expect(await svc.send(ten, deviceId: 'phone-b'), isA<Queued>());
    expect(db.outboxCount('phone-b'), 1);
    final secret = add('ghp_${'aB3dE5fG7hJ9kL1mN2pQ4rS6tU8vW0xY2zA4'}');
    expect(((await svc.send(secret, deviceId: 'phone-a')) as Refused).message, 'Hidden clips never sync to your phone');
  });

  test('THEME: the resolved mode, and the accent or null for Bone; pushTheme sends it again', () async {
    expect(themePayload(const Settings(theme: 'auto'), Brightness.dark), (mode: 'oled', accent: null));
    expect(themePayload(const Settings(theme: 'auto'), Brightness.light), (mode: 'light', accent: null));
    expect(themePayload(const Settings(theme: 'dark', uiAccent: '#7C7CFF'), Brightness.light), (mode: 'dark', accent: '#7C7CFF'));
    expect(themePayload(const Settings(theme: 'oled', uiAccent: '#ECECF1'), Brightness.dark).accent, isNull);
    final c = await online(a, pskA);
    settings = const Settings(theme: 'light', uiAccent: '#5BC0BE');
    svc.pushTheme();
    await until(() => c.inbox.where((e) => e.type == 'THEME').length == 2);
    expect(c.inbox.lastWhere((e) => e.type == 'THEME').payload, {'mode': 'light', 'accent': '#5BC0BE'});
  });

  test('start purges outbox rows older than 24 h', () async {
    await svc.stop();
    final x = add('old');
    db.enqueueResend('phone-a', x, nowMs: DateTime.now().millisecondsSinceEpoch - 25 * 3600 * 1000);
    await svc.start();
    expect(db.outboxCount('phone-a'), 0);
  });
}
