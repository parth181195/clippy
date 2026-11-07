import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:clippy_desktop/native/sodium.dart';
import 'package:clippy_desktop/sync/advertiser.dart';
import 'package:clippy_desktop/sync/envelope.dart';
import 'package:clippy_desktop/sync/frame.dart';
import 'package:crypto/crypto.dart';

/// No Avahi in unit tests.
class NoAds implements Advertiser {
  @override
  bool active = false;
  @override
  Future<bool> start({required String name, required String deviceId, required int port, required String version}) async => false;
  @override
  Future<void> stop() async {}
}

/// A phone, as the test drives it: its own ed25519 key from its id.
class TestPhone {
  TestPhone(this.id, {this.name = 'Pixel 8'})
      : keys = Sodium.instance.signKeypair(seed: Uint8List.fromList(sha256.convert(utf8.encode('phone:$id')).bytes));
  final String id, name;
  final ({Uint8List publicKey, Uint8List secretKey}) keys;
  late WebSocket ws;
  late Uint8List psk;
  final inbox = <Envelope>[];
  final _closed = Completer<int?>();

  StreamSubscription<dynamic>? _sub;

  /// Stops reading: pings go unanswered, as a phone that fell off Wi-Fi.
  void pause() => _sub?.pause();

  Future<void> connect(int port, Uint8List withPsk) async {
    psk = withPsk;
    ws = await WebSocket.connect('ws://127.0.0.1:$port');
    _sub = ws.listen((m) {
      final plain = openFrame(psk, m as String);
      if (plain != null) inbox.add(Envelope.decode(utf8.decode(plain))!);
    }, onDone: () => _closed.isCompleted ? null : _closed.complete(ws.closeCode));
  }

  /// Sees each frame as sent, as a sniffer on the LAN would.
  void Function(String frame)? tap;

  String send(String plugin, String type, Map<String, Object?> payload, {int? ts}) {
    final e = Envelope(plugin, type, payload, ts: ts, from: (deviceId: id, name: name));
    final frame = sealFrame(psk, utf8.encode(e.encode()));
    tap?.call(frame);
    ws.add(frame);
    return e.id;
  }

  /// HELLO as phone 0.4.0 (or 0.3.1, or broken on purpose) builds it.
  String hello({String kind = '040', int? ts, String? as}) {
    final t = ts ?? DateTime.now().millisecondsSinceEpoch;
    final who = as ?? id;
    final nonce = base64.encode(Sodium.instance.randomBytes(16));
    final signed = utf8.encode('$who|${kind == 'badsig' ? t + 1 : t}|$nonce');
    return send('core', 'HELLO', {
      'device_id': who,
      'name': name,
      'version': kind == '031' ? '0.3.1' : '0.4.0',
      if (kind != '031') 'app_version': '0.4.0',
      if (kind != '031') 'os': 'Android 15',
      'pubkey': base64.encode(keys.publicKey),
      if (kind != 'nosig') 'nonce': nonce,
      if (kind != 'nosig') 'signature': base64.encode(Sodium.instance.signDetached(signed, keys.secretKey)),
    }, ts: t);
  }

  Future<bool> acked(String helloId, {Duration within = const Duration(seconds: 2)}) async {
    final end = DateTime.now().add(within);
    while (DateTime.now().isBefore(end)) {
      if (inbox.any((e) => e.type == 'ACK' && e.payload['ref_id'] == helloId)) return true;
      if (_closed.isCompleted) return false;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    return false;
  }

  /// The close code, or null if still open after [within].
  Future<int?> closed({Duration within = const Duration(seconds: 2)}) =>
      _closed.future.timeout(within, onTimeout: () => null);

  bool get isClosed => _closed.isCompleted;

  Future<void> close([int code = 1000]) => ws.close(code);
}

Future<void> until(bool Function() ok, {Duration within = const Duration(seconds: 3)}) async {
  final end = DateTime.now().add(within);
  while (!ok() && DateTime.now().isBefore(end)) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}
