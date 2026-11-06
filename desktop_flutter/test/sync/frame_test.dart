import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:clippy_desktop/sync/frame.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final v = jsonDecode(File('test/sync/fixtures/vectors.json').readAsStringSync()) as Map<String, Object?>;
  Uint8List b(String k) => base64.decode(v[k] as String);

  test("Electron's frames open; sealing with its nonce gives its frame byte for byte", () {
    final json = v['envelope_json'] as String;
    expect(utf8.decode(openFrame(b('psk'), v['frame'] as String)!), json);
    expect(utf8.decode(openFrame(b('psk'), v['random_frame'] as String)!), json);
    expect(sealFrame(b('psk'), utf8.encode(json), nonce: b('nonce')), v['frame']);
    final mine = sealFrame(b('psk'), utf8.encode(json));
    expect(utf8.decode(openFrame(b('psk'), mine)!), json);
    expect(mine, isNot(v['frame'])); // a fresh nonce each time
  });

  test('a wrong key, 23 bytes, bad base64 or nothing gives null', () {
    final frame = v['frame'] as String;
    expect(openFrame(Uint8List(32), frame), isNull);
    expect(openFrame(b('psk'), base64.encode(Uint8List(23))), isNull);
    expect(openFrame(b('psk'), base64.encode(Uint8List(40))), isNull);
    expect(openFrame(b('psk'), '!!not base64!!'), isNull);
    expect(openFrame(b('psk'), ''), isNull);
    expect(openFrame(Uint8List(5), frame), isNull);
  });
}
