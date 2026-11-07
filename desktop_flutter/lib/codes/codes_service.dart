import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../data/clippy_db.dart';
import '../data/settings.dart';
import 'otp.dart';
import 'otpauth.dart';
import 'safe_storage.dart';

/// A code's metadata: what the panel may know (never the secret, P09-23).
class CodeEntry {
  const CodeEntry(
      {required this.id,
      required this.issuer,
      required this.account,
      required this.kind,
      required this.algorithm,
      required this.digits,
      required this.period,
      required this.counter,
      required this.pinned,
      required this.tags});
  final int id;
  final String issuer, account;
  final OtpKind kind;
  final OtpAlgorithm algorithm;
  final int digits, period, counter;
  final bool pinned;
  final List<String> tags;
}

/// The code to show now: [code] is null when the secret can't be read
/// ([broken], "Needs re-import").
class CodeNow {
  const CodeNow({required this.id, this.code, this.next, required this.remaining, this.broken = false});
  final int id;
  final String? code, next;
  final int remaining;
  final bool broken;
}

class CodeInput {
  const CodeInput(
      {required this.issuer,
      required this.account,
      required this.secret,
      required this.kind,
      required this.algorithm,
      required this.digits,
      required this.period,
      this.counter = 0});
  final String issuer, account, secret;
  final OtpKind kind;
  final OtpAlgorithm algorithm;
  final int digits, period, counter;
}

String normSecret(String s) => s.replaceAll(RegExp(r'[\s-]'), '').replaceAll(RegExp(r'=+$'), '').toUpperCase();
String secretFingerprint(String s) => sha256.convert(utf8.encode(normSecret(s))).toString();

/// Two-factor codes (P09-*): the one place secrets are decrypted, a port of
/// v0.4.2's electron/codes.ts. The panel gets metadata and generated codes;
/// a pasted or copied code goes out as Clippy's own write, never a clip
/// (P09-08), and the clipboard clears 30 s later if it still holds it.
class CodesService extends ChangeNotifier {
  CodesService({
    required this.db,
    required SafeStorage storage,
    required this.settings,
    required this.writeText,
    required this.readText,
    this.reopen,
    int Function()? nowMs,
  })  : _storage = storage,
        _now = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  final ClippyDb db;
  final Settings Function() settings;
  SafeStorage _storage;

  /// The key holder; replaced when the keyring opens later.
  SafeStorage get storage => _storage;

  /// Opens the keyring again; [interactive] runs its dialog (opening Codes).
  final Future<SafeStorage> Function({bool interactive})? reopen;
  bool _reopening = false;
  DateTime? _lastReopen;

  /// Why there's no key, in the words every screen uses.
  String get keyringProblem => _storage.locked
      ? 'Keyring locked: unlock it, then reopen Codes.'
      : 'No system keyring — codes can’t be stored.';

  /// When Codes opens without a key: ask the keyring again, with its
  /// dialog, at most every 20 s (final review, M4: a locked keyring at
  /// start meant no codes for the whole session).
  Future<void> retryKeyring({bool interactive = true}) async {
    final again = reopen;
    final last = _lastReopen;
    if (again == null || _storage.available || _reopening) return;
    if (last != null && DateTime.now().difference(last) < const Duration(seconds: 20)) return;
    _reopening = true;
    _lastReopen = DateTime.now();
    try {
      final s = await again(interactive: interactive);
      if (s.available || s.locked != _storage.locked) {
        _storage = s;
        notifyListeners();
      }
    } finally {
      _reopening = false;
    }
  }

  /// Clippy's own clipboard write (never captured) and a read of it.
  final Future<void> Function(String text) writeText;
  final Future<String?> Function() readText;
  final int Function() _now;

  Timer? _clearTimer;
  DateTime? _clearAt;

  /// While a cleared-after-30-s code is on the clipboard (P09-09).
  Duration? get clearsIn {
    final at = _clearAt;
    if (at == null) return null;
    final left = at.difference(DateTime.fromMillisecondsSinceEpoch(_now()));
    return left.isNegative ? Duration.zero : left;
  }

  static OtpKind _kind(String k) => OtpKind.values.firstWhere((v) => v.name == k, orElse: () => OtpKind.totp);

  CodeEntry _entry(Map<String, Object?> r) => CodeEntry(
        id: r['id'] as int,
        issuer: r['issuer'] as String,
        account: r['account'] as String? ?? '',
        kind: _kind(r['kind'] as String),
        algorithm: OtpAlgorithm.fromDb(r['algorithm'] as String? ?? 'SHA1'),
        digits: r['digits'] as int,
        period: r['period'] as int,
        counter: r['counter'] as int,
        pinned: r['pinned'] == 1,
        tags: [for (final t in (jsonDecode(r['tags_json'] as String? ?? '[]') as List? ?? const [])) if (t is String) t],
      );

  List<CodeEntry> list() => [for (final r in db.otpRows()) _entry(r)];
  int count() => db.otpCount();

  OtpParams _params(Map<String, Object?> r, {int? counter}) => OtpParams(
        kind: _kind(r['kind'] as String),
        secret: storage.decrypt(r['secret_enc'] as Uint8List),
        algorithm: OtpAlgorithm.fromDb(r['algorithm'] as String? ?? 'SHA1'),
        digits: r['digits'] as int,
        period: r['period'] as int,
        counter: counter ?? r['counter'] as int,
      );

  /// Every code now, with the next one in the last 5 s when Show next code
  /// is on (P09-03, P09-05).
  List<CodeNow> now(int nowMs) => [
        for (final r in db.otpRows())
          () {
            final id = r['id'] as int;
            try {
              final p = _params(r);
              if (p.kind == OtpKind.hotp) return CodeNow(id: id, code: generate(p, nowMs), remaining: 0);
              final left = secondsRemaining(p.period, nowMs);
              final next = settings().codesShowNext && left <= 5 ? generate(p, nowMs + p.period * 1000) : null;
              return CodeNow(id: id, code: generate(p, nowMs), next: next, remaining: left);
            } catch (_) {
              return CodeNow(id: id, remaining: 0, broken: true);
            }
          }(),
      ];

  /// The code to paste or copy now; stamps last_used_at (P09-40).
  String? codeFor(int id, int nowMs) {
    final r = db.otpRow(id);
    if (r == null) return null;
    try {
      final code = generate(_params(r), nowMs);
      db.updateOtp(id, lastUsedAt: nowMs);
      return code;
    } catch (_) {
      return null;
    }
  }

  /// HOTP: advance the counter and return the new code (P09-12).
  String? hotpNext(int id) {
    final r = db.otpRow(id);
    if (r == null || r['kind'] != 'hotp') return null;
    final next = (r['counter'] as int) + 1;
    db.updateOtp(id, counter: next);
    notifyListeners();
    try {
      return generate(_params(r, counter: next), _now());
    } catch (_) {
      return null;
    }
  }

  /// The issuer a code is stored under: its own, else its account, else
  /// "Unnamed" (v0.4.2's rule).
  static String storedIssuer(String issuer, String account) =>
      issuer.trim().isNotEmpty ? issuer.trim() : (account.trim().isNotEmpty ? account.trim() : 'Unnamed');

  /// Compared as stored, so a code added with no issuer is found again
  /// (plan 4's carried minor; v0.4.2 missed it too).
  bool isDuplicate(String secret, String issuer, String account) =>
      db.otpExists(secretFingerprint(secret), storedIssuer(issuer, account), account.trim());

  ({int? id, String? error}) _insert(OtpParams p, String issuer, String account, EnteDisplay? d) {
    final id = db.insertOtp(
      issuer: storedIssuer(issuer, account),
      account: account.trim(),
      kind: p.kind.name,
      algorithm: p.algorithm.dbName,
      digits: p.digits,
      period: p.period,
      counter: p.counter,
      secretEnc: storage.encrypt(normSecret(p.secret)),
      fingerprint: secretFingerprint(p.secret),
      pinned: d?.pinned ?? false,
      position: d?.position ?? 0,
      tags: d?.tags ?? const [],
      note: (d?.note?.isEmpty ?? true) ? null : d!.note,
      nowMs: _now(),
    );
    return (id: id, error: null);
  }

  /// Add by hand (P09-21).
  ({int? id, String? error}) add(CodeInput c) {
    if (!storage.available) return (id: null, error: keyringProblem);
    if (!isValidBase32(c.secret)) return (id: null, error: 'The secret isn’t valid base32.');
    if (isDuplicate(c.secret, c.issuer, c.account)) return (id: null, error: 'This code is already in Clippy.');
    final r = _insert(
        OtpParams(kind: c.kind, secret: c.secret, algorithm: c.algorithm, digits: c.digits, period: c.period, counter: c.counter),
        c.issuer,
        c.account,
        null);
    notifyListeners();
    return r;
  }

  /// Add an `otpauth://` link (P09-19).
  ({int? id, String? error}) addUri(String uri) {
    if (!storage.available) return (id: null, error: keyringProblem);
    final ParsedOtp p;
    try {
      p = parseOtpauth(uri);
    } on OtpauthError catch (e) {
      return (id: null, error: e.message);
    }
    if (isDuplicate(p.secret, p.issuer, p.account)) return (id: null, error: 'This code is already in Clippy.');
    final r = _insert(p, p.issuer, p.account, null);
    notifyListeners();
    return r;
  }

  /// Import's commit: in order, keeping Ente's pin, tags, note and order
  /// (P09-31); duplicates are skipped. Returns how many went in.
  int importAll(List<ParsedOtp> items) {
    var n = 0;
    for (final p in items) {
      if (isDuplicate(p.secret, p.issuer, p.account)) continue;
      _insert(p, p.issuer, p.account, p.display);
      n++;
    }
    notifyListeners();
    return n;
  }

  void setPinned(int id, bool v) {
    db.updateOtp(id, pinned: v);
    notifyListeners();
  }

  void rename(int id, String issuer) {
    db.updateOtp(id, issuer: issuer.trim().isEmpty ? 'Unnamed' : issuer.trim());
    notifyListeners();
  }

  void reorder(List<int> ids) {
    db.reorderOtps(ids);
    notifyListeners();
  }

  void delete(int id) {
    db.deleteOtp(id);
    notifyListeners();
  }

  /// Copies the code as Clippy's own write (P09-07) and arms the clear.
  Future<String?> copy(int id, {int? nowMs}) async {
    final code = codeFor(id, nowMs ?? _now());
    if (code == null) return null;
    await writeText(code);
    _armClear(code);
    return code;
  }

  /// After a paste or a copy (P09-09): 30 s later the clipboard is wiped,
  /// only if it still holds the code.
  void armClearAfterPaste(String code) => _armClear(code);

  void _armClear(String code) {
    _clearTimer?.cancel();
    _clearAt = null;
    if (!settings().codesClearClipboard) {
      notifyListeners();
      return;
    }
    _clearAt = DateTime.fromMillisecondsSinceEpoch(_now()).add(const Duration(seconds: 30));
    _clearTimer = Timer(const Duration(seconds: 30), () async {
      _clearAt = null;
      try {
        if (await readText() == code && !_disposed) await writeText('');
      } catch (_) {
        // the clipboard couldn't be read or written: nothing to clear
      }
      if (!_disposed) notifyListeners();
    });
    notifyListeners();
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _clearTimer?.cancel();
    super.dispose();
  }
}
