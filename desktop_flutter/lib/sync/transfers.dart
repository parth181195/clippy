import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../app/mem.dart' show logLine;
import '../data/clip.dart';
import '../data/clippy_db.dart';
import 'envelope.dart';
import 'server.dart';

enum TransferStatus { waiting, running, done, failed }

/// One file or image on its way, as the transfers pane shows it (P12-05).
class Transfer {
  Transfer._(
      {required this.id,
      required this.outbound,
      required this.name,
      required this.kind,
      required this.deviceId,
      required this.deviceName,
      required this.size,
      required this.startedMs,
      this.clipId});
  /// A row as the pane shows it, for widget tests.
  @visibleForTesting
  factory Transfer.forTest(String id,
          {bool outbound = true,
          String name = 'clip.png',
          String deviceName = 'Pixel 8',
          int size = 1000,
          int moved = 0,
          TransferStatus status = TransferStatus.running,
          String? failure,
          Duration? eta}) =>
      Transfer._(
          id: id, outbound: outbound, name: name, kind: 'image', deviceId: 'p1', deviceName: deviceName, size: size, startedMs: 0,
          clipId: 1)
        ..moved = moved
        ..status = status
        ..failure = failure
        ..eta = eta;

  final String id, kind, deviceId, deviceName;
  final bool outbound;
  String name;
  final int size, startedMs;
  int moved = 0, chunksMoved = 0;
  TransferStatus status = TransferStatus.waiting;
  String? failure;
  int? bytesPerSecond;
  Duration? eta;
  final int? clipId;

  // Outbound: the content, read once. Inbound: the offer and one buffer.
  Uint8List? _content, _buffer;
  List<bool>? _got;
  String? _hash, _mime;
  Timer? _timer;
  bool _cancelled = false;
}

/// File transfer (P12-01–P12-09): at most [slots] run at once, the rest wait
/// in order; every failure says why, and an outbound one can be retried.
class Transfers extends ChangeNotifier {
  Transfers(
      {required this.db,
      required this.sessionFor,
      required this.cutThumbnail,
      this.onStored,
      this.onRequeue,
      this.onSettled,
      int Function()? nowMs,
      this.answerWithin = const Duration(seconds: 30),
      this.doneLinger = const Duration(milliseconds: 1500),
      this.slots = 4})
      : _now = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  final ClippyDb db;
  final Session? Function(String deviceId) sessionFor;
  final Future<Uint8List?> Function(Uint8List png) cutThumbnail;

  /// A received clip landed (the panel re-lists).
  final void Function(int clipId, ContentType type)? onStored;

  /// Retry of a send whose phone is away: into its outbox.
  final void Function(String deviceId, int clipId)? onRequeue;

  /// A transfer finished or failed and its buffers were let go: the native
  /// heap is trimmed then, not at the next hide (spec §5.5 rule 4).
  final VoidCallback? onSettled;
  final int Function() _now;
  final Duration answerWithin, doneLinger;
  final int slots;
  final _all = <String, Transfer>{};
  final _order = <String>[];

  /// Running and waiting first, then at most 3 failed (newest kept).
  List<Transfer> get rows {
    final live = [for (final id in _order) if (_all[id]!.status != TransferStatus.failed) _all[id]!];
    final failed = [for (final id in _order) if (_all[id]!.status == TransferStatus.failed) _all[id]!];
    return [...live, ...failed.skip(max(0, failed.length - 3))];
  }

  Transfer? byId(String id) => _all[id];

  /// Puts [t] on show, for widget tests.
  @visibleForTesting
  void debugShow(Transfer t) => _add(t);

  int get running => _all.values.where((t) => t.status == TransferStatus.running).length;

  static String _ext(String mime) => switch (mime) {
        'image/png' => 'png',
        'image/jpeg' => 'jpg',
        'image/gif' => 'gif',
        'image/webp' => 'webp',
        'application/pdf' => 'pdf',
        _ => 'bin',
      };

  /// A name with no path in it.
  static String bareName(String s) {
    final n = s.split(RegExp(r'[/\\]')).where((p) => p.isNotEmpty).lastOrNull ?? '';
    return n.trim().isEmpty ? 'file' : n.trim();
  }

  void _add(Transfer t) {
    _all[t.id] = t;
    _order.add(t.id);
    notifyListeners();
  }

  void _fail(Transfer t, String why, {String? cancelReason}) {
    if (t.status == TransferStatus.failed || t.status == TransferStatus.done) return;
    t
      ..status = TransferStatus.failed
      ..failure = why
      .._content = null
      .._buffer = null;
    t._timer?.cancel();
    if (cancelReason != null) {
      sessionFor(t.deviceId)?.send(Envelope('file_transfer', 'FILE_CANCEL', {'transfer_id': t.id, 'reason': cancelReason}));
    }
    logLine('[sync] transfer ${t.id} failed: $why');
    notifyListeners();
    onSettled?.call();
    _next();
  }

  void _done(Transfer t) {
    t
      ..status = TransferStatus.done
      .._content = null
      .._buffer = null;
    t._timer?.cancel();
    notifyListeners();
    onSettled?.call();
    Timer(doneLinger, () {
      _all.remove(t.id);
      _order.remove(t.id);
      notifyListeners();
    });
    _next();
  }

  /// Sends a clip's image or file to one phone (P12-01, P12-08 ~).
  String send(int clipId, String deviceId, String deviceName) {
    final c = db.syncContent(clipId);
    final size = c?.content.length ?? 0;
    final hash = c == null ? '0' * 64 : sha256.convert(c.content).toString();
    final id = '${_now().toRadixString(16)}-${hash.substring(0, 12)}';
    final kind = c?.type == ContentType.image ? 'image' : 'file';
    final name = c == null ? 'file' : (kind == 'image' ? 'clip-$id.${_ext(c.mime)}' : bareName(c.preview));
    final t = Transfer._(
        id: id, outbound: true, name: name, kind: kind, deviceId: deviceId, deviceName: deviceName, size: size,
        startedMs: _now(), clipId: clipId)
      .._hash = hash
      .._mime = c?.mime;
    _add(t);
    if (c == null) {
      _fail(t, 'That clip is gone');
    } else if (size > maxFileSize) {
      _fail(t, 'Too large to send. Files can be up to 10 MB.');
    } else {
      t._content = c.content;
      _next();
    }
    return id;
  }

  /// Starts what waits, in order, while a slot is free.
  void _next() {
    for (final id in _order) {
      if (running >= slots) return;
      final t = _all[id]!;
      if (t.status != TransferStatus.waiting || !t.outbound) continue;
      _offer(t);
    }
  }

  void _offer(Transfer t) {
    final s = sessionFor(t.deviceId);
    if (s == null) return _fail(t, '${t.deviceName} disconnected');
    t.status = TransferStatus.running;
    s.send(Envelope('file_transfer', 'FILE_OFFER', {
      'transfer_id': t.id,
      'name': t.name,
      'mime': t._mime,
      'kind': t.kind,
      'size': t.size,
      'hash': t._hash,
      'chunk_count': (t.size / chunkSize).ceil(),
      'chunk_size': chunkSize,
    }));
    t._timer = Timer(answerWithin, () => _fail(t, '${t.deviceName} didn\'t answer'));
    notifyListeners();
  }

  Future<void> _chunks(Transfer t, int start) async {
    t._timer?.cancel();
    final content = t._content;
    if (content == null) return;
    final count = (t.size / chunkSize).ceil();
    for (var i = start; i < count; i++) {
      final s = sessionFor(t.deviceId);
      if (t._cancelled || t.status != TransferStatus.running) return;
      if (s == null) return _fail(t, '${t.deviceName} disconnected');
      await s.writable; // the socket's pace, so memory stays flat
      if (t._cancelled || t.status != TransferStatus.running) return;
      final end = min((i + 1) * chunkSize, t.size);
      s.send(Envelope('file_transfer', 'FILE_CHUNK',
          {'transfer_id': t.id, 'chunk_index': i, 'data': base64.encode(Uint8List.sublistView(content, i * chunkSize, end))}));
      _progress(t, end - i * chunkSize);
    }
    sessionFor(t.deviceId)?.send(Envelope('file_transfer', 'FILE_DONE', {'transfer_id': t.id, 'ok': true}));
    _done(t);
  }

  void _progress(Transfer t, int bytes) {
    t
      ..moved += bytes
      ..chunksMoved += 1;
    if (t.chunksMoved >= 2) {
      final ms = max(1, _now() - t.startedMs);
      t.bytesPerSecond = (t.moved * 1000 / ms).round();
      final left = t.size - t.moved;
      t.eta = t.bytesPerSecond! > 0 ? Duration(milliseconds: (left * 1000 / t.bytesPerSecond!).round()) : null;
    }
    notifyListeners();
  }

  /// FILE_* from a phone that said HELLO.
  Future<void> handle(Session s, Envelope e) async {
    final p = e.payload;
    final id = p['transfer_id'];
    if (id is! String) return;
    final t = _all[id];
    switch (e.type) {
      case 'FILE_ACCEPT':
        if (t == null || !t.outbound || t.deviceId != s.deviceId || t.status != TransferStatus.running) return;
        final start = p['start_chunk'] is num ? (p['start_chunk'] as num).toInt() : 0;
        unawaited(_chunks(t, start.clamp(0, (t.size / chunkSize).ceil())));
      case 'FILE_CANCEL':
        if (t == null || t.deviceId != s.deviceId) return;
        final reason = p['reason'];
        _fail(t, reason == 'too_large' ? 'Too large for the phone. Files can be up to 10 MB.' : 'Cancelled on ${t.deviceName}');
      case 'FILE_OFFER':
        _offered(s, id, p);
      case 'FILE_CHUNK':
        if (t == null || t.outbound || t.deviceId != s.deviceId || t.status != TransferStatus.running) return;
        final i = p['chunk_index'], data = p['data'];
        final count = t._got!.length;
        if (i is! num || i.toInt() < 0 || i.toInt() >= count || data is! String) {
          return _fail(t, '${t.deviceName} sent a broken file', cancelReason: 'invalid');
        }
        final Uint8List bytes;
        try {
          bytes = base64.decode(data);
        } on FormatException {
          return _fail(t, '${t.deviceName} sent a broken file', cancelReason: 'invalid');
        }
        final at = i.toInt() * chunkSize;
        final want = min(chunkSize, t.size - at);
        if (bytes.length != want) return _fail(t, 'It arrived damaged', cancelReason: 'invalid');
        t._buffer!.setRange(at, at + want, bytes);
        if (!t._got![i.toInt()]) {
          t._got![i.toInt()] = true;
          _progress(t, want);
        }
        _idle(t);
      case 'FILE_DONE':
        if (t == null || t.outbound || t.deviceId != s.deviceId || t.status != TransferStatus.running) return;
        await _store(t);
    }
  }

  void _idle(Transfer t) {
    t._timer?.cancel();
    t._timer = Timer(answerWithin, () => _fail(t, '${t.deviceName} stopped sending'));
  }

  /// An offer is checked before anything is kept (Review Focus 5).
  void _offered(Session s, String id, Map<String, Object?> p) {
    final name = s.deviceName ?? 'Your phone';
    final size = p['size'] is num ? (p['size'] as num).toInt() : -1;
    final count = p['chunk_count'] is num ? (p['chunk_count'] as num).toInt() : -1;
    final cs = p['chunk_size'] is num ? (p['chunk_size'] as num).toInt() : chunkSize;
    final kind = p['kind'] is String ? p['kind'] as String : 'file';
    final hash = p['hash'] is String ? p['hash'] as String : '';
    final t = Transfer._(
        id: id,
        outbound: false,
        name: bareName(p['name'] is String ? p['name'] as String : 'file'),
        kind: kind,
        deviceId: s.deviceId!,
        deviceName: name,
        size: max(0, size),
        startedMs: _now());
    void refuse(String why, String reason) {
      _add(t);
      t.status = TransferStatus.failed;
      t.failure = why;
      s.send(Envelope('file_transfer', 'FILE_CANCEL', {'transfer_id': id, 'reason': reason}));
      logLine('[sync] refused offer $id: $why');
      notifyListeners();
    }

    if (size > maxFileSize) return refuse('$name tried to send a file over 10 MB', 'too_large');
    if (size <= 0 || cs != chunkSize || count != (size / chunkSize).ceil() || (kind != 'image' && kind != 'file') ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(hash)) {
      return refuse('$name sent a broken file', 'invalid');
    }
    t
      .._buffer = Uint8List(size)
      .._got = List.filled(count, false)
      .._hash = hash
      .._mime = p['mime'] is String ? p['mime'] as String : 'application/octet-stream'
      ..status = TransferStatus.running;
    _add(t);
    s.send(Envelope('file_transfer', 'FILE_ACCEPT', {'transfer_id': id, 'start_chunk': 0}));
    _idle(t);
  }

  /// Checked whole, then kept: an image or file clip from that phone, with a
  /// native thumbnail; content already there is bumped to the top (P12-04).
  Future<void> _store(Transfer t) async {
    final bytes = t._buffer!;
    if (!t._got!.every((g) => g) || sha256.convert(bytes).toString() != t._hash) {
      return _fail(t, 'It arrived damaged');
    }
    final type = t.kind == 'image' ? ContentType.image : ContentType.file;
    final now = _now();
    final r = db.insertClip(
        type: type,
        content: bytes,
        mime: t._mime!,
        preview: t.name,
        sourceApp: 'from ${t.deviceName}',
        nowMs: now,
        sourceDeviceId: t.deviceId,
        sourceDeviceName: t.deviceName);
    if (!r.wasNew) db.bumpClip(r.id, now);
    if (type == ContentType.image) {
      final thumb = await cutThumbnail(bytes);
      if (thumb != null) db.setThumbnail(r.id, thumb);
    }
    _done(t);
    onStored?.call(r.id, type);
  }

  /// × on a row: tells the phone, and the row goes (P12-06).
  void cancel(String id) {
    final t = _all[id];
    if (t == null) return;
    t._cancelled = true;
    t._timer?.cancel();
    if (t.status == TransferStatus.running) {
      sessionFor(t.deviceId)?.send(Envelope('file_transfer', 'FILE_CANCEL', {'transfer_id': id, 'reason': 'user_cancelled'}));
    }
    _all.remove(id);
    _order.remove(id);
    notifyListeners();
    _next();
  }

  void dismiss(String id) {
    _all.remove(id);
    _order.remove(id);
    notifyListeners();
  }

  /// Retry on a failed send: again, or into the outbox while the phone's away.
  Future<void> retry(String id) async {
    final t = _all[id];
    if (t == null || !t.outbound || t.status != TransferStatus.failed || t.clipId == null) return;
    dismiss(id);
    if (sessionFor(t.deviceId) == null) {
      onRequeue?.call(t.deviceId, t.clipId!);
      return;
    }
    send(t.clipId!, t.deviceId, t.deviceName);
  }

  /// A phone's session ended: what was moving with it failed.
  void sessionClosed(String deviceId) {
    for (final t in _all.values.toList()) {
      if (t.deviceId == deviceId && t.status == TransferStatus.running) _fail(t, '${t.deviceName} disconnected');
    }
  }

  @override
  void dispose() {
    for (final t in _all.values) {
      t._timer?.cancel();
    }
    super.dispose();
  }
}
