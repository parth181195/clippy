import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:clippy_desktop/sync/envelope.dart';
import 'package:clippy_desktop/sync/frame.dart';
import 'package:clippy_desktop/sync/server.dart';
import 'package:flutter_test/flutter_test.dart';

final _rnd = Random(7);
Uint8List key(int v) => Uint8List.fromList(List.filled(32, v));
String hello(Uint8List psk, String id) =>
    sealFrame(psk, utf8.encode(Envelope('core', 'HELLO', {'device_id': id}).encode()));

/// A client that does the handshake itself and then misbehaves on purpose.
class RawClient {
  RawClient._(this.socket, this.response);
  final Socket socket;
  final String response;
  final _buf = BytesBuilder();
  bool closed = false;

  static Future<RawClient> connect(int port, {Map<String, String> extra = const {}, String from = '127.0.0.1'}) async {
    final s = await Socket.connect(InternetAddress.loopbackIPv4, port, sourceAddress: from);
    final k = base64.encode(List.generate(16, (_) => _rnd.nextInt(256)));
    s.write('GET / HTTP/1.1\r\nHost: x\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n'
        'Sec-WebSocket-Key: $k\r\nSec-WebSocket-Version: 13\r\n'
        '${extra.entries.map((e) => '${e.key}: ${e.value}\r\n').join()}\r\n');
    final head = Completer<String>();
    final c = RawClient._(s, '');
    final b = BytesBuilder();
    late final StreamSubscription<Uint8List> sub;
    sub = s.listen((d) {
      if (!head.isCompleted) {
        b.add(d);
        final text = latin1.decode(b.toBytes());
        final end = text.indexOf('\r\n\r\n');
        if (end >= 0) {
          head.complete(text.substring(0, end));
          c._buf.add(b.toBytes().sublist(end + 4));
        }
      } else {
        c._buf.add(d);
      }
    }, onDone: () {
      c.closed = true;
      if (!head.isCompleted) head.complete('');
    }, onError: (_) => c.closed = true);
    c._sub = sub;
    return RawClient._withHead(c, await head.future);
  }

  static RawClient _withHead(RawClient c, String head) => RawClient._(c.socket, head)
    .._sub = c._sub
    .._buf.add(c._buf.takeBytes())
    ..closedRef = c;
  late StreamSubscription<Uint8List> _sub;
  RawClient? closedRef;
  bool get isClosed => closedRef?.closed ?? closed;

  /// A masked text frame, as clients must send.
  void text(String s) => frame(utf8.encode(s));

  void frame(List<int> payload, {int opcode = 1, int? claim}) {
    final n = claim ?? payload.length;
    final mask = List.generate(4, (_) => _rnd.nextInt(256));
    final h = BytesBuilder()..addByte(0x80 | opcode);
    if (n < 126) {
      h.addByte(0x80 | n);
    } else if (n < 65536) {
      h
        ..addByte(0x80 | 126)
        ..add([n >> 8, n & 255]);
    } else {
      h
        ..addByte(0x80 | 127)
        ..add([for (var i = 7; i >= 0; i--) (n >> (8 * i)) & 255]);
    }
    h.add(mask);
    socket.add(h.toBytes());
    socket.add([for (var i = 0; i < payload.length; i++) payload[i] ^ mask[i % 4]]);
  }

  /// Idempotent: pauses are counted, and timers drifting under load would
  /// otherwise leave the reader paused for good.
  void pause() {
    if (!_sub.isPaused) _sub.pause();
  }

  void resume() {
    while (_sub.isPaused) {
      _sub.resume();
    }
  }
}

void main() {
  late SyncServer server;
  late List<Candidate> cands;
  final got = <(Session, Envelope)>[];
  final closed = <Session>[];

  Future<void> start({Duration ping = const Duration(seconds: 10), Duration keyWithin = const Duration(seconds: 10)}) async {
    got.clear();
    closed.clear();
    cands = [(psk: key(1), source: KeySource.paired, deviceId: 'p1'), (psk: key(2), source: KeySource.paired, deviceId: 'p2')];
    server = SyncServer(
        candidates: () => cands,
        onEnvelope: (s, e) => got.add((s, e)),
        onClosed: closed.add,
        address: InternetAddress.loopbackIPv4,
        port: 0,
        ping: ping,
        keyWithin: keyWithin);
    await server.start();
  }

  tearDown(() => server.stop());

  Future<void> until(bool Function() ok, {Duration within = const Duration(seconds: 3)}) async {
    final end = DateTime.now().add(within);
    while (!ok() && DateTime.now().isBefore(end)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  test("keying: a phone's PSK, the pending code's; a stranger is closed; a bad frame doesn't re-key", () async {
    await start();
    cands.insert(0, (psk: key(9), source: KeySource.pending, deviceId: null));
    final a = await WebSocket.connect('ws://127.0.0.1:${server.port}');
    a.add(hello(key(2), 'p2'));
    await until(() => got.isNotEmpty);
    final s = got.single.$1;
    expect((s.keyedBy, s.keyDeviceId, got.single.$2.type), (KeySource.paired, 'p2', 'HELLO'));
    a.add(hello(key(1), 'p1')); // another phone's key on a keyed session: dropped
    a.add(Uint8List.fromList([1, 2, 3])); // binary: ignored
    a.add(hello(key(2), 'p2'));
    await until(() => got.length == 2);
    expect((got.length, s.keyDeviceId), (2, 'p2'));
    final b = await WebSocket.connect('ws://127.0.0.1:${server.port}');
    b.add(hello(key(9), 'new'));
    await until(() => got.length == 3);
    expect(got.last.$1.keyedBy, KeySource.pending);
    final c = await WebSocket.connect('ws://127.0.0.1:${server.port}');
    c.listen((_) {}); // a client handles the close frame only while listening
    c.add(hello(key(5), 'stranger'));
    await c.done.timeout(const Duration(seconds: 3));
    expect(c.closeCode, 1008);
    await a.close();
    await b.close();
  });

  test('strangers: 1 MiB before a key is cut at 64 KiB; silence; a crowd; plain HTTP (Review Focus 5)', () async {
    await start(keyWithin: const Duration(milliseconds: 400));
    final rss = ProcessInfo.currentRss;
    final g = await RawClient.connect(server.port);
    expect(g.response, startsWith('HTTP/1.1 101'));
    final junk = Uint8List(1024 * 1024);
    g.frame(junk.sublist(0, 70 * 1024), claim: junk.length);
    await until(() => g.isClosed);
    expect(g.isClosed, true);
    expect(ProcessInfo.currentRss - rss, lessThan(4 * 1024 * 1024));
    final quiet = await RawClient.connect(server.port);
    await until(() => quiet.isClosed, within: const Duration(seconds: 2));
    expect(quiet.isClosed, true);
    await server.stop();
    await start();
    // Four may wait per host (M5 review, M1); a fifth from it is turned away.
    final crowd = [for (var i = 0; i < 4; i++) await RawClient.connect(server.port)];
    final fifth = await RawClient.connect(server.port);
    expect(fifth.response, startsWith('HTTP/1.1 503'));
    for (final c in crowd) {
      c.socket.destroy();
    }
    final http = await (await HttpClient().getUrl(Uri.parse('http://127.0.0.1:${server.port}/'))).close();
    expect(http.statusCode, 404);
    await http.drain<void>();
    await until(() => server.sessions.isEmpty);
    final ok = await WebSocket.connect('ws://127.0.0.1:${server.port}');
    ok.add(hello(key(1), 'p1'));
    await until(() => got.isNotEmpty);
    expect(got.single.$1.keyDeviceId, 'p1');
    await ok.close();
  });

  test('no permessage-deflate, even when the phone offers it', () async {
    await start();
    final c = await RawClient.connect(server.port, extra: {'Sec-WebSocket-Extensions': 'permessage-deflate; client_max_window_bits'});
    expect(c.response, startsWith('HTTP/1.1 101'));
    expect(c.response.toLowerCase(), isNot(contains('sec-websocket-extensions')));
    final w = await WebSocket.connect('ws://127.0.0.1:${server.port}', compression: CompressionOptions.compressionDefault);
    w.add(hello(key(1), 'p1'));
    await until(() => got.isNotEmpty);
    expect(got, isNotEmpty);
    await w.close();
    c.socket.destroy();
  });

  test("a phone that stops answering pings is closed within two pings, and it isn't a close from the phone", () async {
    await start(ping: const Duration(milliseconds: 200));
    final c = await RawClient.connect(server.port);
    c.text(hello(key(1), 'p1'));
    await until(() => got.isNotEmpty);
    final s = got.single.$1;
    final t0 = DateTime.now();
    await until(() => closed.isNotEmpty, within: const Duration(seconds: 2));
    expect(closed, [s]);
    expect(DateTime.now().difference(t0), lessThan(const Duration(milliseconds: 900)));
    expect(s.peerClosed, false);
    final w = await WebSocket.connect('ws://127.0.0.1:${server.port}');
    w.add(hello(key(2), 'p2'));
    await until(() => got.length == 2);
    await w.close(1000); // the phone backgrounding
    await until(() => closed.length == 2);
    expect(closed.last.peerClosed, true);
  });

  test('backpressure: 320 chunks to a slow reader keep under 5 frames queued', () async {
    await start();
    final c = await RawClient.connect(server.port);
    c.text(hello(key(1), 'p1'));
    await until(() => got.isNotEmpty);
    final s = got.single.$1;
    c.pause();
    final slow = Timer.periodic(const Duration(milliseconds: 5), (_) {
      c.resume();
      Future<void>.delayed(const Duration(milliseconds: 1), c.pause);
    });
    var most = 0, waits = 0;
    final chunk = {'transfer_id': 't', 'chunk_index': 0, 'data': base64.encode(Uint8List(32768))};
    for (var i = 0; i < 320; i++) {
      if (s.queued >= 2) waits++;
      await s.writable;
      s.send(Envelope('file_transfer', 'FILE_CHUNK', chunk));
      most = max(most, s.queued);
    }
    slow.cancel();
    c.resume();
    expect(most, lessThan(5));
    expect(waits, greaterThan(0)); // the socket really pushed back: 14 MB doesn't fit its buffers
    c.socket.destroy();
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('routing: sendTo reaches one phone; stop frees the port; a taken port throws', () async {
    await start();
    final a = await WebSocket.connect('ws://127.0.0.1:${server.port}');
    final b = await WebSocket.connect('ws://127.0.0.1:${server.port}');
    final inA = <String>[], inB = <String>[];
    a.listen((m) => inA.add(utf8.decode(openFrame(key(1), m as String)!)));
    b.listen((m) => inB.add(utf8.decode(openFrame(key(2), m as String)!)));
    a.add(hello(key(1), 'p1'));
    b.add(hello(key(2), 'p2'));
    await until(() => got.length == 2);
    server.sendTo('p2', Envelope('core', 'THEME', {'mode': 'dark'}));
    await until(() => inB.isNotEmpty);
    expect((inA.length, inB.length), (0, 1));
    final port = server.port;
    await server.stop();
    await until(() => closed.length == 2);
    expect(closed, hasLength(2));
    final again = SyncServer(
        candidates: () => const [], onEnvelope: (_, _) {}, onClosed: (_) {}, address: InternetAddress.loopbackIPv4, port: port);
    await again.start();
    final third = SyncServer(
        candidates: () => const [], onEnvelope: (_, _) {}, onClosed: (_) {}, address: InternetAddress.loopbackIPv4, port: port);
    await expectLater(third.start(), throwsA(isA<SocketException>()));
    await again.stop();
  });

  // The M5 review's C1: the HTTP stage is ours, bounded from the first byte.
  group('before the upgrade', () {
    Future<(Socket, Future<String>)> raw(String head, {String from = '127.0.0.1'}) async {
      final s = await Socket.connect(InternetAddress.loopbackIPv4, server.port, sourceAddress: from);
      final got = BytesBuilder();
      final done = Completer<String>();
      s.listen(got.add, onDone: () => done.complete(latin1.decode(got.toBytes())), onError: (_) {
        if (!done.isCompleted) done.complete(latin1.decode(got.toBytes()));
      });
      s.write(head);
      return (s, done.future);
    }

    String upgrade(List<String> lines) => 'GET /x HTTP/1.1\r\nHost: x\r\n${lines.map((l) => '$l\r\n').join()}\r\n';
    const k = 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==', v = 'Sec-WebSocket-Version: 13';

    test('more than 8 KiB of head is cut at once; a head that never ends is cut at the deadline', () async {
      await start(keyWithin: const Duration(milliseconds: 600));
      final big = await raw('GET / HTTP/1.1\r\nX-A: ${'a' * 9000}');
      final t0 = DateTime.now();
      await big.$2.timeout(const Duration(seconds: 2));
      expect(DateTime.now().difference(t0), lessThan(const Duration(milliseconds: 500)));
      final slow = await raw('GET / HTTP/1.1\r\nHost: x\r\n');
      await slow.$2.timeout(const Duration(seconds: 2));
      expect(server.sessions, isEmpty);
    });

    test("Connection as a list or repeated is an upgrade; odd requests get 400, plain ones 404", () async {
      await start();
      Future<String> first(String head) async => (await (await raw(head)).$2.timeout(const Duration(seconds: 3))).split('\r\n').first;
      // Firefox's list, and the same header twice: both upgrade (the 101 keeps them open).
      for (final c in [
        ['Connection: keep-alive, Upgrade'],
        ['Connection: keep-alive', 'Connection: Upgrade'],
      ]) {
        final h = await raw(upgrade(['Upgrade: websocket', ...c, v, k]));
        await until(() => server.sessions.isNotEmpty);
        expect(server.sessions, isNotEmpty, reason: '$c');
        h.$1.destroy();
        await until(() => server.sessions.isEmpty);
      }
      expect(await first(upgrade(['Upgrade: websocket', 'Connection: Upgrade', v, k, k])), 'HTTP/1.1 400 Bad Request');
      expect(await first(upgrade(['Upgrade: websocket', 'Connection: Upgrade', 'Sec-WebSocket-Version: 8', k])),
          'HTTP/1.1 400 Bad Request');
      expect(await first('GET / HTTP/1.1\r\nno colon here\r\n\r\n'), 'HTTP/1.1 400 Bad Request');
      expect(await first('POST / HTTP/1.1\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n$v\r\n$k\r\n\r\n'),
          'HTTP/1.1 400 Bad Request');
      expect(await first('GET / HTTP/1.1\r\nHost: x\r\n\r\n'), 'HTTP/1.1 404 Not Found');
    });

    test('the request and the first frame in one write: the frame is read', () async {
      await start();
      final s = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
      s.listen((_) {}, onError: (_) {});
      final payload = utf8.encode(hello(key(1), 'p1'));
      final mask = [1, 2, 3, 4];
      final frame = BytesBuilder()
        ..addByte(0x81)
        ..addByte(0x80 | 126)
        ..add([payload.length >> 8, payload.length & 255])
        ..add(mask)
        ..add([for (var i = 0; i < payload.length; i++) payload[i] ^ mask[i % 4]]);
      s.add([...utf8.encode(upgrade(['Upgrade: websocket', 'Connection: Upgrade', v, k])), ...frame.toBytes()]);
      await until(() => got.isNotEmpty);
      expect(got.single.$1.keyDeviceId, 'p1');
      s.destroy();
    });

    test('four may wait per host: a fifth from it gets 503, another host still gets in; stop drops the waiting', () async {
      await start();
      final quiet = [for (var i = 0; i < 4; i++) await raw('GET / HTTP/1.1\r\n')];
      final fifth = await raw(upgrade(['Upgrade: websocket', 'Connection: Upgrade', v, k]));
      expect((await fifth.$2.timeout(const Duration(seconds: 3))).split('\r\n').first, 'HTTP/1.1 503 Service Unavailable');
      final other = await RawClient.connect(server.port, from: '127.0.0.2');
      expect(other.response, startsWith('HTTP/1.1 101'));
      other.socket.destroy();
      await server.stop();
      for (final q in quiet) {
        await q.$2.timeout(const Duration(seconds: 2));
      }
      await start();
    });
  });
}
