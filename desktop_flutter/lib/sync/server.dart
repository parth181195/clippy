import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../app/mem.dart' show logLine;
import 'envelope.dart';
import 'frame.dart';
import 'guarded_socket.dart';

enum KeySource { pending, paired }

/// A key a first frame may be sealed with: the waiting code's, then each
/// phone's (v0.4.2's order).
typedef Candidate = ({Uint8List psk, KeySource source, String? deviceId});

/// One phone's WebSocket (P11-07).
class Session {
  Session._(this.id, this.peer, this._ws, this._guard);
  final String id;
  final InternetAddress peer;
  final WebSocket _ws;
  final GuardedSocket _guard;
  Uint8List? _psk;
  KeySource? keyedBy;

  /// The phone the key belongs to, and, after HELLO, its id and name.
  String? keyDeviceId, deviceId, deviceName;
  bool _weClosed = false;

  /// Frames written but not yet taken by the socket, by their wire size:
  /// a frame counts as out once the OS has accepted its bytes.
  final _inFlight = <int>[];
  int _written = 0;
  Completer<void>? _drained;

  /// Completes when at most one frame waits for the socket: a file sender
  /// awaits it before each chunk, so other envelopes interleave and memory
  /// stays flat (plan 5 Call 2).
  Future<void> get writable {
    if (_inFlight.length < 2 || _weClosed) return Future.value();
    return (_drained ??= Completer<void>()).future;
  }

  int get queued => _inFlight.length;

  void _onWritten(int bytes) {
    _written += bytes;
    while (_inFlight.isNotEmpty && _written >= _inFlight.first) {
      _written -= _inFlight.removeAt(0);
    }
    if (_inFlight.isEmpty) _written = 0; // pings and close frames go out too
    if (_inFlight.length < 2) {
      _drained?.complete();
      _drained = null;
    }
  }

  static int _wireSize(int n) => n + 2 + (n < 126 ? 0 : (n < 65536 ? 2 : 8));

  /// The phone closed with a close frame (it backgrounds this way), not a
  /// ping timeout or a dead socket (plan 5 Call 7).
  bool get peerClosed {
    final code = _ws.closeCode;
    return !_weClosed && code != null && code != WebSocketStatus.goingAway && code != 1005 && code != 1006;
  }

  bool get keyed => _psk != null;

  /// Still open for sends: not closed by either side.
  bool get open => !_weClosed && _ws.readyState == WebSocket.open;

  /// What dart:io read as the close code (null while open).
  int? get closeCode => _ws.closeCode;

  /// Bytes the peer sent before proving a key.
  int get bytesBeforeKey => _guard.bytesBeforeKey;

  void send(Envelope e) {
    final psk = _psk;
    // After our close the state still reads open, but the sink refuses.
    if (psk == null || _weClosed || _ws.readyState != WebSocket.open) return;
    final frame = sealFrame(psk, utf8.encode(e.encode()));
    _inFlight.add(_wireSize(frame.length));
    _ws.add(frame);
  }

  void close([int code = 1000]) {
    if (_weClosed) return;
    _weClosed = true;
    _drained?.complete();
    _drained = null;
    unawaited(_ws.close(code).catchError((_) {}));
  }
}

/// What a request head asks for (M5 review C1): 101 with the client's key
/// for a WebSocket upgrade, 404 for any other plain request, 400 for
/// anything odd. Any path is taken, as v0.4.2's `ws` server did.
({int status, String? key}) parseUpgrade(Uint8List head) {
  final lines = latin1.decode(head).split('\r\n');
  final request = lines.first.split(' ');
  final headers = <String, List<String>>{};
  for (final line in lines.skip(1)) {
    if (line.isEmpty) continue;
    final colon = line.indexOf(':');
    // No obsolete line folding, no names with spaces: odd, so refused.
    if (colon <= 0 || line.startsWith(' ') || line.startsWith('\t') || line.substring(0, colon).contains(' ')) {
      return (status: 400, key: null);
    }
    (headers[line.substring(0, colon).toLowerCase()] ??= []).add(line.substring(colon + 1).trim());
  }
  Set<String> tokens(String name) =>
      {for (final v in headers[name] ?? const <String>[]) for (final t in v.split(',')) t.trim().toLowerCase()};
  if (request.length != 3 || !request[2].startsWith('HTTP/1.')) return (status: 400, key: null);
  if (!headers.containsKey('upgrade')) return (status: request[0] == 'GET' ? 404 : 400, key: null);
  final keys = headers['sec-websocket-key'] ?? const [];
  if (request[0] != 'GET' ||
      !tokens('upgrade').contains('websocket') ||
      !tokens('connection').contains('upgrade') ||
      (headers['sec-websocket-version'] ?? const []).join(',') != '13' ||
      keys.length != 1 ||
      keys.single.isEmpty) {
    return (status: 400, key: null);
  }
  return (status: 101, key: keys.single);
}

const _reasons = {400: 'Bad Request', 404: 'Not Found', 503: 'Service Unavailable'};
List<int> _plain(int status) =>
    latin1.encode('HTTP/1.1 $status ${_reasons[status]}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n');

/// The phones' WebSocket server on 0.0.0.0:43117 (P11-07), closed to
/// strangers: a connection must send its request within [headLimit] bytes
/// and open its first frame with a known key within [preKeyBytes], all
/// within [keyWithin] of connecting; at most [maxUnkeyedPerHost] may wait
/// from one host and [maxUnkeyed] in all (M5 review C1, M1).
class SyncServer {
  SyncServer(
      {required this.candidates,
      required this.onEnvelope,
      required this.onClosed,
      this.onKeyed,
      InternetAddress? address,
      this.port = syncPort,
      this.ping = const Duration(seconds: 10),
      this.keyWithin = const Duration(seconds: 10),
      this.preKeyBytes = 65536,
      this.headLimit = 8192,
      this.maxUnkeyed = 32,
      this.maxUnkeyedPerHost = 4})
      : address = address ?? InternetAddress.anyIPv4;

  final List<Candidate> Function() candidates;
  final void Function(Session, Envelope) onEnvelope;
  final void Function(Session) onClosed;
  final void Function(Session)? onKeyed;
  final InternetAddress address;
  int port;
  final Duration ping, keyWithin;
  final int preKeyBytes, headLimit, maxUnkeyed, maxUnkeyedPerHost;

  ServerSocket? _listener;
  final _sessions = <Session>{};
  final _upgrading = <GuardedSocket>{};
  final _unkeyed = <String, int>{};
  final _rnd = Random.secure();

  Iterable<Session> get sessions => _sessions;
  bool get running => _listener != null;

  /// Binds; a taken port throws [SocketException].
  Future<void> start() async {
    if (_listener != null) return;
    final l = await ServerSocket.bind(address, port);
    port = l.port;
    _listener = l;
    l.listen(_onSocket, onError: (_) {});
    logLine('[sync] listening on ${address.address}:$port');
  }

  Future<void> stop() async {
    final l = _listener;
    _listener = null;
    for (final g in _upgrading.toList()) {
      g.destroy();
    }
    for (final s in _sessions.toList()) {
      s.close(WebSocketStatus.goingAway);
    }
    await l?.close();
  }

  void sendTo(String deviceId, Envelope e) {
    for (final s in _sessions) {
      if (s.deviceId == deviceId || (s.deviceId == null && s.keyDeviceId == deviceId)) s.send(e);
    }
  }

  void broadcast(Envelope e) {
    for (final s in _sessions) {
      if (s.deviceId != null) s.send(e);
    }
  }

  void dropDevice(String deviceId) {
    for (final s in _sessions.toList()) {
      if (s.deviceId == deviceId || s.keyDeviceId == deviceId) s.close(1008);
    }
  }

  String _id() => [for (var i = 0; i < 8; i++) _rnd.nextInt(256).toRadixString(16).padLeft(2, '0')].join();

  /// A connection takes one of its host's waiting slots until it's keyed or
  /// gone; [release] gives it back once.
  void Function() _slot(String host) {
    _unkeyed[host] = (_unkeyed[host] ?? 0) + 1;
    var held = true;
    return () {
      if (!held) return;
      held = false;
      final n = (_unkeyed[host] ?? 1) - 1;
      n <= 0 ? _unkeyed.remove(host) : _unkeyed[host] = n;
    };
  }

  Future<void> _onSocket(Socket raw) async {
    final host = raw.remoteAddress.address;
    final waiting = _unkeyed.values.fold(0, (a, b) => a + b);
    if ((_unkeyed[host] ?? 0) >= maxUnkeyedPerHost || waiting >= maxUnkeyed) {
      // Answered without reading; whatever it sent is drained, then dropped.
      raw.listen((_) {}, onError: (_) {}, onDone: raw.destroy);
      raw.add(_plain(503));
      unawaited(raw.close().catchError((_) {}));
      Timer(const Duration(seconds: 1), raw.destroy);
      return;
    }
    final release = _slot(host);
    late final Session session;
    var upgraded = false;
    final guard = GuardedSocket(raw,
        limit: preKeyBytes,
        headLimit: headLimit,
        onOverLimit: () => logLine(upgraded ? '[sync] ${session.id}: too much before a key' : '[sync] $host: request too large'));
    _upgrading.add(guard);
    // One deadline from the first byte: the request, the upgrade and a key.
    final deadline = Timer(keyWithin, () {
      if (!upgraded || !session.keyed) guard.destroy();
    });
    final head = await guard.head;
    _upgrading.remove(guard);
    if (head == null || _listener == null) {
      deadline.cancel();
      release();
      guard.destroy();
      return;
    }
    final req = parseUpgrade(head);
    if (req.status != 101) {
      deadline.cancel();
      release();
      guard.refuse(_plain(req.status));
      return;
    }
    // RFC 6455 §4.2.2 by hand, so the socket is guarded throughout; no
    // extensions, as v0.4.2's `ws` (no permessage-deflate).
    final accept = base64.encode(sha1.convert(utf8.encode('${req.key}258EAFA5-E914-47DA-95CA-C5AB0DC85B11')).bytes);
    raw.add(latin1.encode('HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n'
        'Sec-WebSocket-Accept: $accept\r\n\r\n'));
    upgraded = true;
    final ws = WebSocket.fromUpgradedSocket(guard, serverSide: true, compression: CompressionOptions.compressionOff)
      ..pingInterval = ping;
    session = Session._(_id(), raw.remoteAddress, ws, guard);
    _sessions.add(session);
    guard.onWritten = session._onWritten;
    ws.listen((data) {
      if (data is! String) return; // binary frames are ignored, as v0.4.2
      final psk = session._psk;
      if (psk != null) {
        final plain = openFrame(psk, data);
        if (plain == null) return; // a keyed session's bad frame is dropped, never re-keys
        _deliver(session, plain);
        return;
      }
      for (final c in candidates()) {
        final plain = openFrame(c.psk, data);
        if (plain == null) continue;
        session
          .._psk = c.psk
          ..keyedBy = c.source
          ..keyDeviceId = c.deviceId;
        guard.keyed = true;
        deadline.cancel();
        release();
        onKeyed?.call(session);
        _deliver(session, plain);
        return;
      }
      // No key opens it: a forgotten phone or a stranger. v0.4.2 left it
      // open, so a forgotten phone looked connected forever. Its slot is
      // free at once, and the socket goes if it doesn't close in a second.
      release();
      session.close(1008);
      Timer(const Duration(seconds: 1), guard.destroy);
    }, onDone: () {
      deadline.cancel();
      release();
      _sessions.remove(session);
      session._drained?.complete();
      session._drained = null;
      onClosed(session);
    }, onError: (_) {}, cancelOnError: false);
  }

  void _deliver(Session s, Uint8List plain) {
    final String json;
    try {
      json = utf8.decode(plain);
    } on FormatException {
      return;
    }
    final e = Envelope.decode(json);
    if (e != null) onEnvelope(s, e);
  }
}
