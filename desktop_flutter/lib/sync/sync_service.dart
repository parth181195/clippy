import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../app/mem.dart' show logLine;
import '../data/clip.dart';
import '../data/clippy_db.dart';
import '../data/settings.dart';
import '../native/sodium.dart';
import 'advertiser.dart';
import 'clipboard_sync.dart';
import 'delivery.dart';
import 'envelope.dart';
import 'pairing_payload.dart';
import 'server.dart';
import 'syncable.dart';
import 'transfers.dart';

/// Where pairing stands (the Pair view, P11-01–P11-06).
sealed class PairingState {
  const PairingState();
}

class Waiting extends PairingState {
  const Waiting({required this.qrJson, required this.shortCode, required this.expiresAtMs, required this.host, required this.hostName});
  final String qrJson, shortCode, host, hostName;
  final int expiresAtMs;
}

class Expired extends PairingState {
  const Expired();
}

class Failed extends PairingState {
  const Failed(this.reason);
  final String reason;
}

class Paired extends PairingState {
  const Paired(this.phone);
  final PairedDevice phone;
}

/// A paired phone as Devices and the caption show it.
class PhoneStatus {
  const PhoneStatus(
      {required this.device,
      required this.connected,
      required this.lastActivityMs,
      required this.waiting,
      this.problem,
      this.notResponding = false});
  final PairedDevice device;
  final bool connected, notResponding;
  final int? lastActivityMs;
  final int waiting;

  /// Why its last HELLO was refused, in the person's words.
  final String? problem;
}

/// The desktop side of sync (plan 5): pairing, HELLO and its refusals,
/// unpairing, and the server's lifecycle. It runs only while a phone is
/// paired or a code waits (v0.4.2), so with no phone it adds nothing.
class SyncService extends ChangeNotifier {
  SyncService(
      {required this.db,
      required this.settings,
      required this.version,
      Advertiser Function()? advertiser,
      InternetAddress? bindAddress,
      this.port = syncPort,
      this.hostOverride,
      Future<String?> Function()? lanAddress,
      Brightness Function()? brightness,
      this.inFlightWindow = const Duration(seconds: 20),
      this.ping = const Duration(seconds: 10),
      Future<Uint8List?> Function(Uint8List png)? cutThumbnail,
      Duration transferAnswerWithin = const Duration(seconds: 30),
      VoidCallback? afterTransfer,
      int Function()? nowMs})
      : _advertiser = advertiser ?? AvahiAdvertiser.new,
        _bind = bindAddress ?? InternetAddress.anyIPv4,
        _lan = lanAddress ?? defaultLanAddress,
        _brightness = brightness ?? (() => PlatformDispatcher.instance.platformBrightness),
        _cutThumbnail = cutThumbnail ?? ((_) async => null),
        _answerWithin = transferAnswerWithin,
        _afterTransfer = afterTransfer,
        _now = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  final ClippyDb db;
  final Settings Function() settings;
  final String version;
  final Advertiser Function() _advertiser;
  final InternetAddress _bind;
  int port;

  /// A test-only address for the QR (tool/it's loopback).
  final String? hostOverride;
  final Future<String?> Function() _lan;
  final Brightness Function() _brightness;
  final int Function() _now;

  /// How long an explicit send waits before it counts as sent: two ping
  /// rounds (plan 5 Call 7).
  final Duration inFlightWindow;

  /// The server's ping: a phone that stops answering is closed after two.
  final Duration ping;

  final Future<Uint8List?> Function(Uint8List png) _cutThumbnail;
  final Duration _answerWithin;
  final VoidCallback? _afterTransfer;

  /// Files and images on their way (P12).
  late final Transfers transfers = Transfers(
      db: db,
      sessionFor: (id) => _connected().where((s) => s.deviceId == id).firstOrNull,
      cutThumbnail: _cutThumbnail,
      onStored: (id, type) => onRemoteClip?.call(id, type),
      onRequeue: (deviceId, clipId) {
        db.enqueueResend(deviceId, clipId, nowMs: _now());
        notifyListeners();
      },
      nowMs: _now,
      answerWithin: _answerWithin,
      onSettled: _afterTransfer);

  /// The panel re-lists, and a link gets its preview.
  void Function(int clipId, ContentType type)? onRemoteClip;

  final _delivery = <int, Delivery>{};
  final _inFlight = <String, List<({int clipId, int createdAt, int sentAt, String phone})>>{};
  final _notResponding = <String>{};

  SyncServer? _server;
  Advertiser? _ads;
  ({Uint8List psk, String qrId, int ts})? _pending;
  final _consumed = <String>{};
  Timer? _expiry;
  final _pairing = ValueNotifier<PairingState?>(null);
  final _problems = <String, String>{};
  final _activity = <String, int>{};

  ValueListenable<PairingState?> get pairing => _pairing;

  /// Another program had the port when the server started (Devices says so).
  bool portInUse = false;

  /// The address phones reach this computer at (Devices).
  Future<String?> lanAddress() async => hostOverride ?? await _lan();
  bool get listening => _server?.running ?? false;
  bool get discoverable => _ads?.active ?? false;
  Iterable<Session> get sessions => _server?.sessions ?? const [];

  /// After the ACK, in this order: THEME, the backfill to this phone only
  /// (v0.4.2 sent it to every phone), then its outbox.
  @protected
  void afterHello(Session s) {
    _notResponding.remove(s.deviceId);
    s.send(_theme());
    _drain(s.deviceId!, carried: _backfill(s));
  }

  /// Envelopes other than HELLO and UNPAIR, from a session that said HELLO.
  @protected
  void handle(Session s, Envelope e) {
    if (e.plugin == 'core' && e.type == 'SYNC_REQUEST') {
      _backfill(s);
      return;
    }
    if (e.plugin == 'clipboard' && e.type == 'CLIP_NEW') return _incoming(s, e);
    handleFile(s, e);
  }

  /// FILE_*: received whatever "Accept clips from phone" and incognito say
  /// (P12-04): a sent file is deliberate.
  @protected
  void handleFile(Session s, Envelope e) {
    if (e.plugin == 'file_transfer') unawaited(transfers.handle(s, e));
  }

  /// A session ended: a send still in its window either counts as sent (the
  /// phone closed it, as it does going to the background) or goes back to
  /// the outbox, and the phone isn't responding (plan 5 Call 7).
  @protected
  void sessionClosed(Session s) {
    final id = s.deviceId;
    if (id == null || _stopping) return; // our own stop: nothing to judge
    transfers.sessionClosed(id);
    if (!db.pairedDevices().any((d) => d.deviceId == id)) return; // unpaired meanwhile
    final now = _now();
    final pending = _inFlight.remove(id) ?? const [];
    final live = [for (final p in pending) if (now - p.sentAt < inFlightWindow.inMilliseconds) p];
    if (live.isEmpty || s.peerClosed) {
      for (final p in live) {
        _delivery[p.clipId] = SentTo(p.phone, now);
      }
      return;
    }
    _notResponding.add(id);
    for (final p in live) {
      db.enqueueResend(id, p.clipId, nowMs: now, createdAt: p.createdAt);
      _delivery[p.clipId] = NotDelivered(p.phone, '${p.phone} isn\'t responding · will retry');
    }
    logLine('[sync] $id stopped responding: ${live.length} back in the outbox');
  }

  @protected
  int nowMs() => _now();

  @protected
  void touch(String deviceId) {
    _activity[deviceId] = _now();
    _phones = null;
  }

  Future<void> start() async {
    _stopping = false;
    db.purgeOutbox(_now()); // older than 24 h (v0.4.2, at every launch)
    if (db.pairedDevices().isEmpty) return;
    try {
      await _bringUp();
      portInUse = false;
    } on SocketException catch (e) {
      portInUse = true;
      logLine('[sync] port $port: ${e.osError?.message ?? e.message}');
      notifyListeners();
    }
  }

  Future<void> _bringUp() async {
    if (_server?.running ?? false) return;
    final server = SyncServer(
        candidates: _candidates,
        onEnvelope: _onEnvelope,
        onClosed: (s) {
          if (_stopping) return;
          sessionClosed(s);
          notifyListeners();
        },
        address: _bind,
        port: port,
        ping: ping);
    await server.start();
    _server = server;
    port = server.port;
    final primary = db.pairedDevices().firstOrNull;
    final ads = _ads = _advertiser();
    unawaited(ads
        .start(name: primary?.name ?? 'clippy-desktop', deviceId: primary?.deviceId ?? 'clippy-desktop', port: port, version: version)
        .then((_) => notifyListeners()));
    notifyListeners();
  }

  Future<void> _stopServer() async {
    final s = _server, a = _ads;
    _server = null;
    _ads = null;
    await a?.stop();
    await s?.stop();
    notifyListeners();
  }

  List<Candidate> _candidates() {
    final p = _pending;
    return [
      if (p != null && _now() - p.ts <= pairingTtlMs && !_consumed.contains(p.qrId))
        (psk: p.psk, source: KeySource.pending, deviceId: null),
      for (final d in db.pairedDevices()) (psk: d.psk, source: KeySource.paired, deviceId: d.deviceId),
    ];
  }

  /// A fresh code (P11-02, P11-03): the QR carries this desktop's identity,
  /// a new PSK and qr_id, and the LAN address.
  Future<void> beginPairing() async {
    final host = hostOverride ?? await _lan();
    if (host == null) {
      _pairing.value = const Failed('Connect to Wi-Fi or Ethernet first');
      return;
    }
    try {
      await _bringUp();
    } on SocketException {
      portInUse = true;
      _pairing.value = Failed('Port $port is in use by another program');
      return;
    }
    portInUse = false;
    final s = Sodium.instance;
    final id = db.deviceIdentity();
    final psk = s.randomBytes(32);
    final qrId = [for (final b in s.randomBytes(16)) b.toRadixString(16).padLeft(2, '0')].join();
    final ts = _now();
    _pending = (psk: psk, qrId: qrId, ts: ts);
    final hostName = Platform.localHostname;
    final payload = PairingPayload(deviceId: id.deviceId, name: hostName, host: host, psk: psk, pubkey: id.publicKey, ts: ts, qrId: qrId, port: port);
    _pairing.value =
        Waiting(qrJson: payload.encode(), shortCode: shortCode(psk), expiresAtMs: ts + pairingTtlMs, host: host, hostName: hostName);
    _expiry?.cancel();
    _expiry = Timer(const Duration(milliseconds: pairingTtlMs), () {
      if (_pairing.value is Waiting && _pending?.qrId == qrId) _pairing.value = const Expired();
    });
    logLine('[sync] pairing code waiting');
  }

  void cancelPairing() {
    _pending = null;
    _expiry?.cancel();
    _pairing.value = null;
    if (db.pairedDevices().isEmpty) unawaited(_stopServer());
  }

  /// The phones as the panel shows them, worked out once per change: every
  /// card, the stage and the caption ask on each build.
  List<PhoneStatus> phones() => _phones ??= _readPhones();
  List<PhoneStatus>? _phones;

  List<PhoneStatus> _readPhones() => [
        for (final d in db.pairedDevices())
          PhoneStatus(
            device: d,
            connected: sessions.any((s) => s.deviceId == d.deviceId),
            lastActivityMs: _activity[d.deviceId],
            waiting: waitingFor(d.deviceId),
            problem: _problems[d.deviceId],
            notResponding: notResponding(d.deviceId),
          ),
      ];

  /// Its outbox, plus what the next backfill will carry (at most 50).
  @protected
  int waitingFor(String deviceId) {
    final queued = db.outboxCount(deviceId);
    if (sessions.any((s) => s.deviceId == deviceId)) return queued;
    final seen = db.pairedDevices().where((d) => d.deviceId == deviceId).firstOrNull?.lastSeen ?? 0;
    return queued + (settings().autoSyncOutgoing ? backfillIds(db, sinceMs: seen).length : 0);
  }

  @protected
  bool notResponding(String deviceId) => _notResponding.contains(deviceId);

  Delivery? deliveryOf(int clipId) => _delivery[clipId];

  Iterable<Session> _connected() => sessions.where((s) => s.deviceId != null);

  String _labelOf(String deviceId) =>
      db.pairedDevices().where((d) => d.deviceId == deviceId).firstOrNull?.label ?? 'your phone';

  Envelope _theme() {
    final t = themePayload(settings(), _brightness());
    return Envelope('core', 'THEME', {'mode': t.mode, 'accent': t.accent});
  }

  /// When the resolved theme or accent changes (main compares them).
  void pushTheme() {
    final e = _theme();
    for (final s in _connected()) {
      s.send(e);
    }
  }

  /// The backfill; returns what it carried, so the drain doesn't send it
  /// twice (v0.4.2 did).
  Set<int> _backfill(Session s) {
    if (!settings().autoSyncOutgoing) return const {};
    final sent = <int>{};
    for (final id in backfillIds(db)) {
      final c = db.syncContent(id);
      if (c == null) continue;
      s.send(clipNew(c));
      sent.add(id);
    }
    touch(s.deviceId!);
    return sent;
  }

  /// A new local capture (only the capture pipeline calls this, P11-12):
  /// every connected phone, inlined up to 4 KB, never a masked clip.
  void onLocalClip(int id, ContentType type) {
    _phones = null; // what waits for an offline phone just grew
    if (!settings().autoSyncOutgoing || !textShaped(type)) return;
    final summary = db.summaryOf(id);
    if (summary == null) return;
    if (!syncable(summary)) {
      _delivery[id] = const NeverSyncs();
      return;
    }
    final c = db.syncContent(id);
    if (c == null) return;
    final phones = _connected().toList();
    if (c.content.length > inlineLimit) _delivery[id] = const TooBigToAutoSync();
    if (phones.isEmpty) return;
    final e = clipNew(c);
    for (final s in phones) {
      s.send(e);
      touch(s.deviceId!);
    }
    if (c.content.length <= inlineLimit) _delivery[id] = SentTo(_labelOf(phones.first.deviceId!), _now());
    notifyListeners();
  }

  void _incoming(Session s, Envelope e) {
    if (!settings().autoSyncIncoming) return;
    final c = incomingClip(e);
    if (c == null) return;
    final deviceId = e.from?.deviceId ?? s.deviceId!;
    final name = e.from?.name.isNotEmpty ?? false ? e.from!.name : (s.deviceName ?? 'phone');
    // Stored whatever incognito says (P06-05): the phone's deliberate copy.
    final r = db.insertClip(
        type: c.type,
        content: Uint8List.fromList(c.content),
        mime: c.mime,
        preview: c.preview,
        sourceApp: 'from $name',
        nowMs: _now(),
        sourceDeviceId: deviceId,
        sourceDeviceName: name);
    if (r.wasNew) onRemoteClip?.call(r.id, c.type);
  }

  /// The phone Send goes to: the most recently active connected one, else
  /// the most recently seen.
  String? defaultTarget() {
    final connected = _connected().map((s) => s.deviceId!).toSet();
    final phones = db.pairedDevices();
    if (phones.isEmpty) return null;
    int act(String id) => _activity[id] ?? 0;
    final live = phones.where((d) => connected.contains(d.deviceId)).toList()
      ..sort((a, b) => act(b.deviceId).compareTo(act(a.deviceId)));
    if (live.isNotEmpty) return live.first.deviceId;
    return (phones.toList()..sort((a, b) => b.lastSeen.compareTo(a.lastSeen))).first.deviceId;
  }

  /// Send to phone (P11-19): a text-shaped clip in full to one phone, or
  /// into its outbox while it's away. Masked clips never.
  Future<SendResult> send(int clipId, {String? deviceId}) async {
    final summary = db.summaryOf(clipId);
    if (summary == null) return const Refused('That clip is gone');
    if (isMaskedClipOrSecret(summary)) return const Refused('Hidden clips never sync to your phone');
    final target = deviceId ?? defaultTarget();
    if (target == null) return const Refused('No phone paired');
    final name = _labelOf(target);
    if (!textShaped(summary.type)) return sendFile(clipId, target, name);
    final session = _connected().where((s) => s.deviceId == target).firstOrNull;
    if (session == null) {
      db.enqueueResend(target, clipId, nowMs: _now());
      _delivery[clipId] = WaitingFor(name);
      notifyListeners();
      return Queued(name);
    }
    _sendLive(session, clipId, _now(), name);
    return Sent(name);
  }

  /// An image or file: a transfer to that phone only (P12-08 ~), or its
  /// outbox while it's away.
  @protected
  Future<SendResult> sendFile(int clipId, String deviceId, String name) async {
    if (!_connected().any((s) => s.deviceId == deviceId)) {
      db.enqueueResend(deviceId, clipId, nowMs: _now());
      _delivery[clipId] = WaitingFor(name);
      notifyListeners();
      return Queued(name);
    }
    return Transferring(transfers.send(clipId, deviceId, name), name);
  }

  @protected
  bool isMaskedClipOrSecret(ClipSummary c) => textShaped(c.type) && !syncable(c);

  bool _sendLive(Session s, int clipId, int createdAt, String name, {bool alreadySent = false}) {
    final c = db.syncContent(clipId);
    if (c == null) return false;
    if (!alreadySent) s.send(clipNew(c, inlineAll: true));
    final now = _now();
    (_inFlight[s.deviceId!] ??= []).add((clipId: clipId, createdAt: createdAt, sentAt: now, phone: name));
    _delivery[clipId] = Sending(name);
    touch(s.deviceId!);
    Timer(inFlightWindow, () {
      if (_stopping) return;
      final list = _inFlight[s.deviceId];
      if (list == null) return;
      list.removeWhere((p) {
        if (p.clipId != clipId || p.sentAt != now) return false;
        if (_delivery[clipId] is Sending) _delivery[clipId] = SentTo(name, _now());
        return true;
      });
      notifyListeners();
    });
    notifyListeners();
    return true;
  }

  /// A phone's outbox, FIFO; it stops at the first error (v0.4.2). What
  /// the backfill just [carried] isn't sent again, only watched.
  void _drain(String deviceId, {Set<int> carried = const {}}) {
    final name = _labelOf(deviceId);
    for (final e in db.outboxFor(deviceId)) {
      final s = _connected().where((x) => x.deviceId == deviceId).firstOrNull;
      if (s == null) {
        db.bumpOutbox(e.id, 'the phone went away');
        return;
      }
      final id = e.clipId;
      if (id == null || db.syncContent(id) == null) {
        db.removeOutbox(e.id);
        continue;
      }
      final summary = db.summaryOf(id);
      if (summary != null && isMaskedClipOrSecret(summary)) {
        db.removeOutbox(e.id); // queued before it read as a secret: never
        continue;
      }
      if (summary != null && !textShaped(summary.type)) {
        transfers.send(id, deviceId, name);
        db.removeOutbox(e.id);
        continue;
      }
      _sendLive(s, id, e.createdAt, name, alreadySent: carried.contains(id));
      db.removeOutbox(e.id);
    }
  }

  /// The caption's Retry: drains now what's connected; for a phone that's
  /// away, says what's true (the desktop can't call a phone).
  Future<String?> retry() async {
    String? message;
    for (final d in db.pairedDevices()) {
      if (_connected().any((s) => s.deviceId == d.deviceId)) {
        _notResponding.remove(d.deviceId);
        _drain(d.deviceId);
      } else if (waitingFor(d.deviceId) > 0 || _notResponding.contains(d.deviceId)) {
        message ??= 'Clips go when ${d.label} reconnects. Open Clippy on the phone.';
      }
    }
    notifyListeners();
    return message;
  }

  void rename(String deviceId, String label) {
    db.renameDevice(deviceId, label);
    notifyListeners();
  }

  /// Forget a phone (P11-16): tell it, close its sessions, drop its row.
  Future<void> unpair(String deviceId) async {
    _server?.sendTo(deviceId, Envelope('core', 'UNPAIR', const {}));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    _server?.dropDevice(deviceId);
    _forget(deviceId);
  }

  void _forget(String deviceId) {
    db.deletePairing(deviceId);
    _problems.remove(deviceId);
    _activity.remove(deviceId);
    if (db.pairedDevices().isEmpty && _pending == null) unawaited(_stopServer());
    notifyListeners();
  }

  bool _stopping = false;

  Future<void> stop() async {
    _stopping = true;
    _expiry?.cancel();
    _inFlight.clear();
    await _stopServer();
  }

  void _refuse(Session s, String deviceId, String reason) {
    logLine('[sync] HELLO refused for $deviceId: $reason');
    _problems[deviceId] = reason;
    s.close(1008);
    notifyListeners();
  }

  void _onEnvelope(Session s, Envelope e) {
    if (e.type == 'HELLO' && e.plugin == 'core') return _hello(s, e);
    final id = s.deviceId;
    if (id == null) return; // nothing before HELLO
    touch(id);
    if (e.type == 'UNPAIR' && e.plugin == 'core') {
      // The session's phone, whatever `from` says (v0.4.2 trusted `from`).
      logLine('[sync] UNPAIR from $id');
      _server?.dropDevice(id);
      _forget(id);
      return;
    }
    handle(s, e);
  }

  void _hello(Session s, Envelope e) {
    final p = e.payload;
    String str(String k) => p[k] is String ? p[k] as String : '';
    final deviceId = str('device_id').isEmpty ? 'phone' : str('device_id');
    final name = str('name').isEmpty ? 'phone' : str('name');
    Uint8List? b64(String k) {
      try {
        return str(k).isEmpty ? null : base64.decode(str(k));
      } on FormatException {
        return null;
      }
    }

    final pubkey = b64('pubkey');
    final os = p['os'] is String ? p['os'] as String : null;
    final appVersion = p['app_version'] is String ? p['app_version'] as String : null;
    if (s.keyedBy == KeySource.pending) {
      // Only a session opened with the code's key pairs (plan 5 Call 5).
      final pending = _pending;
      if (pending == null || _now() - pending.ts > pairingTtlMs || _consumed.contains(pending.qrId)) {
        s.close(1008);
        return;
      }
      _consumed.add(pending.qrId);
      _pending = null;
      _expiry?.cancel();
      db.savePairing(
          deviceId: deviceId,
          name: name,
          pubkey: pubkey != null && pubkey.length == 32 ? pubkey : Uint8List(0),
          psk: pending.psk,
          nowMs: _now(),
          os: os,
          appVersion: appVersion);
      logLine('[sync] paired with $deviceId');
      final phone = db.pairedDevices().firstWhere((d) => d.deviceId == deviceId);
      _pairing.value = Paired(phone);
      return _accept(s, e, deviceId, name);
    }
    // A phone already paired: its HELLO must name the phone its key is.
    final keyId = s.keyDeviceId!;
    var devices = db.pairedDevices();
    if (deviceId != keyId) {
      final keyRow = devices.where((d) => d.deviceId == keyId).firstOrNull;
      // v0.4.2's legacy heal, only for a keyless row (v0.1's 'clippy-phone');
      // v0.4.2 also renamed keyed rows, so a stranger with a used code could.
      if (keyRow != null && keyRow.pubkey.length != 32 && db.healDeviceId(keyId, deviceId)) {
        logLine('[sync] healed $keyId → $deviceId');
        devices = db.pairedDevices();
      } else {
        return _refuse(s, keyId, 'Refused: a phone using ${keyRow?.label ?? 'this'}\'s key called itself something else. Pair it again.');
      }
    }
    final row = devices.where((d) => d.deviceId == deviceId).firstOrNull;
    if (row == null) return _refuse(s, deviceId, 'Refused: this phone isn\'t paired. Pair it again.');
    if (row.pubkey.length == 32) {
      final sig = b64('signature');
      final nonce = str('nonce');
      if (sig == null || nonce.isEmpty) {
        return _refuse(s, deviceId, 'Refused: the phone\'s key doesn\'t match. Pair it again.');
      }
      final skew = (_now() - e.ts).abs();
      if (skew > helloSkewMs) {
        final min = (skew / 60000).round();
        return _refuse(s, deviceId, 'Refused: ${row.label}\'s clock is $min min off');
      }
      if (!Sodium.instance.signVerifyDetached(sig, utf8.encode('$deviceId|${e.ts}|$nonce'), row.pubkey)) {
        return _refuse(s, deviceId, 'Refused: the phone\'s key doesn\'t match. Pair it again.');
      }
    } else if (pubkey != null && pubkey.length == 32) {
      db.setPubkey(deviceId, pubkey); // a legacy row: signatures from now on
    }
    db.markSeen(deviceId, nowMs: _now(), os: os, appVersion: appVersion);
    _problems.remove(deviceId);
    _accept(s, e, deviceId, name);
  }

  void _accept(Session s, Envelope e, String deviceId, String name) {
    s
      ..deviceId = deviceId
      ..deviceName = name;
    touch(deviceId);
    s.send(Envelope('core', 'ACK', {'ref_id': e.id}));
    afterHello(s);
    notifyListeners();
  }

  bool _disposed = false;

  /// Late callbacks (a stop finishing, Avahi answering) after dispose stay quiet.
  @override
  void notifyListeners() {
    _phones = null;
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _stopping = true;
    transfers.dispose();
    _expiry?.cancel();
    unawaited(_stopServer());
    _pairing.dispose();
    super.dispose();
  }
}

/// The QR's address: the default route's interface, else a private one on
/// a real interface (plan 5 Call 4).
Future<String?> defaultLanAddress() async {
  String? route;
  try {
    route = defaultRouteInterface(await File('/proc/net/route').readAsString());
  } on FileSystemException {
    route = null;
  }
  final ifs = await NetworkInterface.list(type: InternetAddressType.IPv4);
  return pickLanAddress([for (final i in ifs) for (final a in i.addresses) (iface: i.name, address: a.address)], defaultIface: route);
}
