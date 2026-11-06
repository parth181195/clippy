import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/sync/envelope.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test("encode keeps v0.4.2's key order and leaves out from", () {
    final v = jsonDecode(File('test/sync/fixtures/vectors.json').readAsStringSync()) as Map<String, Object?>;
    final electron = jsonDecode(v['envelope_json'] as String) as Map<String, Object?>;
    final e = Envelope('clipboard', 'CLIP_NEW', electron['payload'] as Map<String, Object?>,
        id: electron['id'] as String, ts: electron['ts'] as int);
    expect(e.encode(), v['envelope_json']);
    expect(e.encode(), isNot(contains('"from"')));
  });

  test("phone 0.4.0's and 0.3.1's HELLOs decode; ts from any number; junk is null", () {
    final hello040 = '{"type":"HELLO","id":"a","ts":1735000000000,"plugin":"core","payload":{"device_id":"p1","name":"Pixel",'
        '"version":"1","pubkey":"x","nonce":"n","signature":"s","app_version":"0.4.0","os":"Android 15"},'
        '"from":{"device_id":"p1","name":"Pixel"}}';
    final e = Envelope.decode(hello040)!;
    expect((e.type, e.plugin, e.ts, e.from?.deviceId, e.from?.name, e.payload['os']),
        ('HELLO', 'core', 1735000000000, 'p1', 'Pixel', 'Android 15'));
    final e031 = Envelope.decode('{"type":"HELLO","id":"b","ts":1.735e12,"plugin":"core","payload":{"device_id":"p1"}}')!;
    expect((e031.ts, e031.from), (1735000000000, null));
    expect(Envelope.decode('{"type":"WHATEVER","id":"c","ts":1,"plugin":"core","payload":{}}')!.type, 'WHATEVER');
    expect(Envelope.decode('{"type":"HELLO","id":"c","ts":1,"plugin":"core"}'), isNull);
    expect(Envelope.decode('{"type":"HELLO","id":"c","ts":"1","plugin":"core","payload":{}}'), isNull);
    expect(Envelope.decode('[1,2]'), isNull);
    expect(Envelope.decode('not json'), isNull);
    expect(Envelope.decode(''), isNull);
  });

  test('uuid4 is a version 4 UUID', () {
    final re = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');
    for (var i = 0; i < 50; i++) {
      expect(uuid4(), matches(re));
    }
  });
}
