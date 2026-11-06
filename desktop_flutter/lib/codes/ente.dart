import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import '../native/sodium.dart';
import 'otpauth.dart';

/// Ente Auth's export formats (P09-28–P09-31): a port of v0.4.2's
/// electron/totp/ente.ts.

enum EnteInput { shareLink, encrypted, plain, unrecognised }

class WrongPasswordError implements Exception {
  const WrongPasswordError();
  @override
  String toString() => 'Wrong password.';
}

class EnteError implements Exception {
  const EnteError(this.message);
  final String message;
  @override
  String toString() => message;
}

class EnteParseResult {
  EnteParseResult();
  final items = <ParsedOtp>[];
  var trashed = 0, invalid = 0;
}

/// Ente's "sensitive" Argon2id limit: a hostile file can't ask for more.
const maxMemLimit = 1024 * 1024 * 1024;

/// Argon2 can't be stopped once it runs (Isolate.kill waits for FFI code),
/// so its cost is capped instead (final review, M4, I1): Ente's strongest
/// preset is 4 passes over 1 GiB; twice that is the most a file may ask.
const maxOpsLimit = 16, maxKdfWork = 8 * maxMemLimit;

final _shareLink = RegExp(r'\bhttps?://(?:[a-z0-9-]+\.)*ente\.(?:io|com)/share(?:[/?#]|\s|$)', caseSensitive: false);
final _otpLine = RegExp(r'^otpauth://', caseSensitive: false);
final _entrySplit = RegExp(r'\r\n?|\n|,(?=\s*otpauth://)', caseSensitive: false);

String _stripBom(String s) => s.isNotEmpty && s.codeUnitAt(0) == 0xfeff ? s.substring(1) : s;

Object? _tryJson(String s) {
  if (!s.startsWith('{')) return null;
  try {
    return jsonDecode(s);
  } catch (_) {
    return null;
  }
}

List<Object?>? _rawItems(Object? v) => v is Map && v['items'] is List ? v['items'] as List : null;

EnteInput detectEnteInput(String content) {
  final t = _stripBom(content).trim();
  if (t.isEmpty) return EnteInput.unrecognised;
  final json = _tryJson(t);
  if (json is Map) {
    if (json['encryptedData'] is String && json['kdfParams'] is Map) return EnteInput.encrypted;
    final items = _rawItems(json);
    if (items != null && items.any((i) => i is Map && i['rawData'] is String)) return EnteInput.plain;
    return EnteInput.unrecognised;
  }
  final lines = t.split(RegExp(r'\r\n?|\n')).map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
  final otp = lines.where(_otpLine.hasMatch).length;
  if (otp > 0 && otp * 2 > lines.length) return EnteInput.plain;
  // Share links hold short-lived codes, never secrets.
  if (_shareLink.hasMatch(t)) return EnteInput.shareLink;
  return EnteInput.unrecognised;
}

/// One otpauth:// URI per line (or comma-separated), or `{"items":[{"rawData"}]}`;
/// trashed codes and bad lines are skipped and counted.
EnteParseResult parseEntePlain(String text) {
  final r = EnteParseResult();
  void add(Object? raw, [Object? display = _none]) {
    if (raw is! String) {
      r.invalid++;
      return;
    }
    ParsedOtp p;
    try {
      p = parseOtpauth(raw);
    } on OtpauthError {
      r.invalid++;
      return;
    }
    // Ente's JSON importer prefers the item's own display.
    if (!identical(display, _none)) {
      final d = parseEnteDisplay(display);
      if (d != null) {
        p = ParsedOtp(
            kind: p.kind, secret: p.secret, algorithm: p.algorithm, digits: p.digits, period: p.period, counter: p.counter,
            issuer: p.issuer, account: p.account, display: d);
      }
    }
    if (p.display?.trashed ?? false) {
      r.trashed++;
      return;
    }
    r.items.add(p);
  }

  final t = _stripBom(text).trim();
  final items = _rawItems(_tryJson(t));
  if (items != null) {
    for (final item in items) {
      if (item is Map) {
        add(item['rawData'], item.containsKey('display') ? item['display'] : _none);
      } else {
        r.invalid++;
      }
    }
    return r;
  }
  for (final entry in t.split(_entrySplit)) {
    final line = entry.trim();
    if (line.isNotEmpty) add(line);
  }
  return r;
}

const _none = Object();

Uint8List _b64(String s) {
  var v = s.trim().replaceAll('-', '+').replaceAll('_', '/');
  while (v.length % 4 != 0) {
    v += '=';
  }
  return base64.decode(v);
}

/// Decrypts an encrypted Ente export (Argon2id, then one secretstream
/// message) to its plain text. Seconds and up to 1 GiB: call it through
/// [decryptInIsolate], never on the UI isolate.
String decryptEnteExport(String json, String password) {
  Object? v;
  try {
    v = jsonDecode(_stripBom(json).trim());
  } catch (_) {
    throw const EnteError('The export file isn’t valid JSON.');
  }
  if (v is! Map ||
      v['encryptedData'] is! String ||
      v['encryptionNonce'] is! String ||
      v['kdfParams'] is! Map ||
      (v['kdfParams'] as Map)['salt'] is! String ||
      (v['kdfParams'] as Map)['memLimit'] is! int ||
      (v['kdfParams'] as Map)['opsLimit'] is! int) {
    throw const EnteError('This isn’t an encrypted Ente Auth export.');
  }
  final version = v['version'] ?? 1;
  if (version != 1) throw EnteError('Unsupported Ente Auth export version ($version).');
  final kdf = v['kdfParams'] as Map;
  final s = Sodium.instance;
  final Uint8List salt, header, cipher;
  try {
    salt = _b64(kdf['salt'] as String);
    header = _b64(v['encryptionNonce'] as String);
    cipher = _b64(v['encryptedData'] as String);
  } on FormatException {
    throw const EnteError('The export’s data isn’t valid base64.');
  }
  final memLimit = kdf['memLimit'] as int, opsLimit = kdf['opsLimit'] as int;
  if (salt.length != s.saltBytes) throw const EnteError('The export’s key salt is malformed.');
  if (header.length != s.headerBytes) throw const EnteError('The export’s encryption header is malformed.');
  if (cipher.length < s.aBytes) throw const EnteError('The export’s encrypted data is truncated.');
  if (memLimit < s.memLimitMin ||
      memLimit > maxMemLimit ||
      opsLimit < s.opsLimitMin ||
      opsLimit > maxOpsLimit ||
      opsLimit * memLimit > maxKdfWork) {
    throw const EnteError('The export uses key-derivation settings Clippy doesn’t support.');
  }
  final key = s.pwhash(utf8.encode(password), salt, opsLimit: opsLimit, memLimit: memLimit);
  try {
    final pulled = s.pull(key, header, cipher);
    if (pulled == null) throw const WrongPasswordError();
    if (pulled.tag != s.tagFinal && pulled.tag != s.tagMessage) {
      throw const EnteError('The export’s encrypted data is malformed.');
    }
    return utf8.decode(pulled.message, allowMalformed: true);
  } finally {
    key.fillRange(0, key.length, 0);
  }
}

/// [decryptEnteExport] on its own isolate, given up on after [timeout] or
/// when [cancel] completes (P09-29). An abandoned isolate finishes its
/// native work and exits; its result is dropped.
/// Isolates still deriving a key after Cancel or the timeout gave up on them.
int _stillRunning = 0;

Future<String> decryptInIsolate(String json, String password,
    {Duration timeout = const Duration(seconds: 60), Future<void>? cancel}) async {
  // A cancelled attempt keeps its core and memory until Argon2 returns: one
  // at a time, so retries can't pile up (final review, M4, I1).
  if (_stillRunning > 0) throw const EnteError('The last attempt is still finishing. Try again in a moment.');
  final done = Completer<String>();
  final port = RawReceivePort();
  port.handler = (Object? msg) {
    port.close();
    if (done.isCompleted) return;
    if (msg is String) {
      done.complete(msg);
    } else if (msg is List && msg.first == 'wrong') {
      done.completeError(const WrongPasswordError());
    } else if (msg is List) {
      done.completeError(EnteError('${msg[1]}'));
    }
  };
  final exited = RawReceivePort();
  _stillRunning++;
  exited.handler = (Object? _) {
    _stillRunning--;
    exited.close();
  };
  final Isolate isolate;
  try {
    isolate = await Isolate.spawn<(SendPort, String, String)>(onExit: exited.sendPort, (args) {
    final (reply, json, password) = args;
    try {
      reply.send(decryptEnteExport(json, password));
    } on WrongPasswordError {
      reply.send(['wrong']);
    } on EnteError catch (e) {
      reply.send(['error', e.message]);
    } catch (e) {
      reply.send(['error', 'Decryption failed: $e']);
    }
  }, (port.sendPort, json, password));
  } catch (_) {
    _stillRunning--;
    exited.close();
    port.close();
    rethrow;
  }
  unawaited(cancel?.then((_) {
    if (!done.isCompleted) done.completeError(const EnteError('Cancelled.'));
  }));
  try {
    return await done.future.timeout(timeout, onTimeout: () => throw const EnteError('Decryption took too long.'));
  } finally {
    port.close();
    isolate.kill(priority: Isolate.immediate);
  }
}
