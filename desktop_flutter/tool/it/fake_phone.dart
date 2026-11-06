// A fake Clippy phone for tool/it/sync.sh: the phone's own wire code
// (mobile/lib/services: crypto_service, envelope, file_transfer_service and
// SyncConnection's _buildHello, _send, sendText, _onMessage) ported onto
// lib/native/sodium.dart and dart:io. It shares nothing else with lib/sync/,
// so the desktop's code isn't testing itself.
//
//   fake_phone --state <dir> [--qr qr.json] [--host H] [--id ID] [--name N]
//              [--hello 040|031|nosig|badsig|skew] [--text T]… [--file PATH --mime M --kind image|file]
//              [--offer-size N] [--bad-hash] [--sync-request] [--unpair] [--listen S]
//
// One connection: HELLO, the actions in order, then it listens for S seconds
// (default 3), accepting and checking any file the desktop offers. Every
// envelope received is printed as one JSON line ("in"), with events ("open",
// "closed", "file"). --qr pairs: host, port and PSK come from the QR and are
// kept in <dir>/state.json for later runs. Only inside tool/it/netns.sh.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:clippy_desktop/native/sodium.dart';
import 'package:crypto/crypto.dart';

final _rnd = Random.secure();
final _sodium = Sodium.instance;

String _uuid() {
  final b = List<int>.generate(16, (_) => _rnd.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

void out(Map<String, Object?> m) => stdout.writeln(jsonEncode(m));

Future<void> main(List<String> argv) async {
  if (Platform.environment['CLIPPY_NETNS'] != '1') {
    stderr.writeln('fake_phone runs only inside tool/it/netns.sh');
    exit(2);
  }
  final opts = <String, List<String>>{};
  for (var i = 0; i < argv.length; i++) {
    final k = argv[i];
    if (!k.startsWith('--')) continue;
    final flag = {'--bad-hash', '--sync-request', '--unpair'}.contains(k);
    opts.putIfAbsent(k.substring(2), () => []).add(flag ? '1' : argv[++i]);
  }
  String? opt(String k) => opts[k]?.last;
  final dir = Directory(opt('state') ?? (throw ArgumentError('--state')))..createSync(recursive: true);
  final stateFile = File('${dir.path}/state.json');
  final state = stateFile.existsSync() ? jsonDecode(stateFile.readAsStringSync()) as Map<String, Object?> : <String, Object?>{};
  if (opt('qr') case final qr?) {
    final q = jsonDecode(File(qr).readAsStringSync()) as Map<String, Object?>;
    state
      ..['host'] = q['host']
      ..['port'] = q['port']
      ..['psk'] = q['psk']
      ..['desktop_id'] = q['device_id'];
  }
  final id = opt('id') ?? (state['id'] as String?) ?? 'phone-1';
  final name = opt('name') ?? (state['name'] as String?) ?? 'Pixel 8';
  state
    ..['id'] = id
    ..['name'] = name;
  stateFile.writeAsStringSync(jsonEncode(state));
  final psk = base64.decode(state['psk'] as String);
  // A stable identity per phone id, as DeviceIdentity keeps one.
  final keys = _sodium.signKeypair(seed: Uint8List.fromList(sha256.convert(utf8.encode('fake-phone:$id')).bytes));
  final host = opt('host') ?? state['host'] as String;
  final port = (state['port'] as num?)?.toInt() ?? 43117;

  late final WebSocket ws;
  try {
    // The phone's IOWebSocketChannel offers permessage-deflate (dart:io's default).
    ws = await WebSocket.connect('ws://$host:$port', compression: CompressionOptions.compressionDefault)
        .timeout(const Duration(seconds: 5));
  } catch (e) {
    out({'event': 'connect_failed', 'error': e.runtimeType.toString()});
    exit(1);
  }
  out({'event': 'open'});
  void send(String plugin, String type, Map<String, Object?> payload, {int? ts, bool stamp = true}) {
    final env = {
      'type': type,
      'id': _uuid(),
      'ts': ts ?? DateTime.now().millisecondsSinceEpoch,
      'plugin': plugin,
      'payload': payload,
      if (stamp) 'from': {'device_id': id, 'name': name},
    };
    final nonce = _sodium.randomBytes(24);
    ws.add(base64.encode([...nonce, ..._sodium.secretboxEasy(utf8.encode(jsonEncode(env)), nonce, psk)]));
    out({'event': 'sent', 'type': type, 'id': env['id']});
  }

  final inbound = <String, ({Map<String, Object?> offer, List<Uint8List?> chunks})>{};
  final outbound = <String, Uint8List>{};
  final done = Completer<void>();
  ws.listen((frame) {
    if (frame is! String) return;
    final bytes = base64.decode(frame);
    final plain = _sodium.secretboxOpenEasy(Uint8List.sublistView(bytes, 24), Uint8List.sublistView(bytes, 0, 24), psk);
    if (plain == null) return out({'event': 'undecryptable'});
    final env = jsonDecode(utf8.decode(plain)) as Map<String, Object?>;
    final p = env['payload'] as Map<String, Object?>;
    final shown = Map<String, Object?>.of(p);
    if (shown['content_inline'] case final String c) {
      final raw = base64.decode(c);
      shown['content_inline'] = raw.length <= 64 ? utf8.decode(raw, allowMalformed: true) : '<${raw.length} bytes>';
      shown['content_sha256'] = sha256.convert(raw).toString();
    }
    if (shown['data'] case final String d) shown['data'] = '<${base64.decode(d).length} bytes>';
    out({'dir': 'in', 'type': env['type'], 'plugin': env['plugin'], 'id': env['id'], 'has_from': env.containsKey('from'), 'payload': shown});
    final tid = p['transfer_id'] as String?;
    switch (env['type']) {
      case 'FILE_OFFER':
        final size = (p['size'] as num).toInt();
        if (size > 10485760) {
          send('file_transfer', 'FILE_CANCEL', {'transfer_id': tid, 'reason': 'too_large'});
        } else {
          inbound[tid!] = (offer: p, chunks: List.filled((p['chunk_count'] as num).toInt(), null));
          send('file_transfer', 'FILE_ACCEPT', {'transfer_id': tid, 'start_chunk': 0});
        }
      case 'FILE_CHUNK':
        final t = inbound[tid];
        final i = (p['chunk_index'] as num).toInt();
        if (t != null && i >= 0 && i < t.chunks.length) t.chunks[i] = base64.decode(p['data'] as String);
      case 'FILE_DONE':
        final t = inbound.remove(tid);
        if (t == null) break;
        final all = [for (final c in t.chunks) ...?c];
        out({
          'event': 'file',
          'name': t.offer['name'],
          'size': all.length,
          'ok': t.chunks.every((c) => c != null) && all.length == t.offer['size'] &&
              sha256.convert(all).toString() == t.offer['hash'],
        });
      case 'FILE_ACCEPT':
        final content = outbound[tid];
        if (content == null) break;
        final start = (p['start_chunk'] as num?)?.toInt() ?? 0;
        final count = (content.length / 32768).ceil();
        for (var i = start; i < count; i++) {
          final end = min((i + 1) * 32768, content.length);
          send('file_transfer', 'FILE_CHUNK',
              {'transfer_id': tid, 'chunk_index': i, 'data': base64.encode(content.sublist(i * 32768, end))});
        }
        send('file_transfer', 'FILE_DONE', {'transfer_id': tid, 'ok': true});
    }
  }, onDone: () {
    out({'event': 'closed', 'code': ws.closeCode});
    if (!done.isCompleted) done.complete();
  }, onError: (_) {
    if (!done.isCompleted) done.complete();
  });

  // HELLO, as SyncConnection._buildHello.
  final hello = opt('hello') ?? '040';
  final ts = DateTime.now().millisecondsSinceEpoch - (hello == 'skew' ? 301000 : 0);
  final nonce = base64.encode(_sodium.randomBytes(16));
  final signed = utf8.encode('$id|${hello == 'badsig' ? ts + 1 : ts}|$nonce');
  send('core', 'HELLO', {
    'device_id': id,
    'name': name,
    'version': hello == '031' ? '0.3.1' : '0.4.0',
    if (hello != '031') 'app_version': '0.4.0',
    if (hello != '031') 'os': 'Android 15',
    'pubkey': base64.encode(keys.publicKey),
    if (hello != 'nosig') 'nonce': nonce,
    if (hello != 'nosig') 'signature': base64.encode(_sodium.signDetached(signed, keys.secretKey)),
  }, ts: ts);
  await Future<void>.delayed(const Duration(milliseconds: 600));

  for (final text in opts['text'] ?? const <String>[]) {
    final bytes = utf8.encode(text);
    // The phone's own hash: a 31-polynomial, not sha256 (the desktop ignores it).
    final hash = bytes.fold<int>(0, (a, b) => (a * 31 + b) & 0x7fffffff).toRadixString(16);
    send('clipboard', 'CLIP_NEW', {
      'kind': 'text',
      'mime': 'text/plain',
      'preview': text.length > 280 ? text.substring(0, 280) : text,
      'hash': hash,
      'content_inline': base64.encode(bytes),
    });
  }
  if (opt('file') case final path?) {
    final content = File(path).readAsBytesSync();
    var hash = sha256.convert(content).toString();
    final tid = '${DateTime.now().millisecondsSinceEpoch.toRadixString(16)}-${hash.substring(0, 12)}';
    if (opt('bad-hash') != null) hash = sha256.convert(utf8.encode('not it')).toString();
    outbound[tid] = content;
    send('file_transfer', 'FILE_OFFER', {
      'transfer_id': tid,
      'name': opt('name-of-file') ?? 'clip-$tid.png',
      'mime': opt('mime') ?? 'image/png',
      'kind': opt('kind') ?? 'image',
      'size': content.length,
      'hash': hash,
      'chunk_count': (content.length / 32768).ceil(),
      'chunk_size': 32768,
    });
  }
  if (opt('offer-size') case final n?) {
    final size = int.parse(n);
    send('file_transfer', 'FILE_OFFER', {
      'transfer_id': '${DateTime.now().millisecondsSinceEpoch.toRadixString(16)}-000000000000',
      'name': 'big.bin',
      'mime': 'application/octet-stream',
      'kind': 'file',
      'size': size,
      'hash': '0' * 64,
      'chunk_count': (size / 32768).ceil(),
      'chunk_size': 32768,
    });
  }
  if (opt('sync-request') != null) send('core', 'SYNC_REQUEST', {});
  if (opt('unpair') != null) send('core', 'UNPAIR', {});
  await Future.any([done.future, Future<void>.delayed(Duration(milliseconds: (double.parse(opt('listen') ?? '3') * 1000).round()))]);
  await ws.close(1000);
  await done.future.timeout(const Duration(seconds: 2), onTimeout: () {});
  exit(0);
}
