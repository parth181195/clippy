import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// HOTP, TOTP and Steam Guard codes (P09-12–P09-14): a port of v0.4.2's
/// electron/totp/otp.ts.

enum OtpKind { totp, hotp, steam }

enum OtpAlgorithm {
  sha1('SHA1'),
  sha256('SHA256'),
  sha512('SHA512');

  const OtpAlgorithm(this.dbName);
  final String dbName;

  static OtpAlgorithm fromDb(String s) =>
      values.firstWhere((a) => a.dbName == s.toUpperCase(), orElse: () => throw FormatException('Unsupported algorithm: $s'));
}

class OtpParams {
  const OtpParams(
      {required this.kind, required this.secret, required this.algorithm, required this.digits, required this.period,
      required this.counter});
  final OtpKind kind;

  /// Base32, as people paste it.
  final String secret;
  final OtpAlgorithm algorithm;
  final int digits, period, counter;
}

const _base32 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
const _steam = '23456789BCDFGHJKMNPQRTVWXY';

/// RFC 4648 base32, lenient about case, spaces, hyphens and trailing
/// padding; leftover bits that don't fill a byte are dropped.
Uint8List base32Decode(String s) {
  final clean = s.replaceAll(RegExp(r'[\s-]'), '').replaceAll(RegExp(r'=+$'), '').toUpperCase();
  if (clean.isEmpty) throw const FormatException('Empty base32 string');
  final out = <int>[];
  var bits = 0, value = 0;
  for (final ch in clean.split('')) {
    final i = _base32.indexOf(ch);
    if (i < 0) throw const FormatException('Invalid base32 character');
    value = ((value << 5) | i) & 0xffff;
    bits += 5;
    if (bits >= 8) {
      bits -= 8;
      out.add((value >> bits) & 0xff);
    }
  }
  if (out.isEmpty) throw const FormatException('Base32 string too short');
  return Uint8List.fromList(out);
}

bool isValidBase32(String s) {
  try {
    base32Decode(s);
    return true;
  } on FormatException {
    return false;
  }
}

/// RFC 4226 §5.3 dynamic truncation to 31 bits.
int _truncated(Uint8List secret, int counter, OtpAlgorithm algorithm) {
  if (counter < 0) throw RangeError('Counter must be a non-negative integer');
  final msg = ByteData(8)..setUint64(0, counter);
  final hash = switch (algorithm) { OtpAlgorithm.sha1 => sha1, OtpAlgorithm.sha256 => sha256, OtpAlgorithm.sha512 => sha512 };
  final digest = Hmac(hash, secret).convert(msg.buffer.asUint8List()).bytes;
  final offset = digest.last & 0x0f;
  return ((digest[offset] << 24) | (digest[offset + 1] << 16) | (digest[offset + 2] << 8) | digest[offset + 3]) & 0x7fffffff;
}

String hotp(Uint8List secret, int counter, {required int digits, required OtpAlgorithm algorithm}) {
  // A 31-bit value has at most 10 decimal digits.
  if (digits < 1 || digits > 10) throw RangeError('Invalid digits: $digits');
  var mod = 1;
  for (var i = 0; i < digits; i++) {
    mod *= 10;
  }
  return '${_truncated(secret, counter, algorithm) % mod}'.padLeft(digits, '0');
}

int _timeCounter(int timeMs, int period) {
  if (period < 1) throw RangeError('Invalid period: $period');
  return timeMs ~/ (period * 1000);
}

String totp(Uint8List secret, int timeMs, {required int digits, required int period, required OtpAlgorithm algorithm}) =>
    hotp(secret, _timeCounter(timeMs, period), digits: digits, algorithm: algorithm);

/// Steam Guard: the HOTP integer as 5 characters of Steam's alphabet.
String steamCode(Uint8List secret, int timeMs, {int period = 30}) {
  var n = _truncated(secret, _timeCounter(timeMs, period), OtpAlgorithm.sha1);
  final out = StringBuffer();
  for (var i = 0; i < 5; i++) {
    out.write(_steam[n % _steam.length]);
    n ~/= _steam.length;
  }
  return out.toString();
}

String generate(OtpParams p, int timeMs) {
  final key = base32Decode(p.secret);
  return switch (p.kind) {
    OtpKind.hotp => hotp(key, p.counter, digits: p.digits, algorithm: p.algorithm),
    OtpKind.steam => steamCode(key, timeMs, period: p.period == 0 ? 30 : p.period),
    OtpKind.totp => totp(key, timeMs, digits: p.digits, period: p.period, algorithm: p.algorithm),
  };
}

/// Whole seconds until the current code rolls over: 1..period, the period
/// itself at an exact boundary.
int secondsRemaining(int period, int timeMs) {
  if (period < 1) throw RangeError('Invalid period: $period');
  final window = period * 1000;
  final elapsed = ((timeMs % window) + window) % window;
  return ((window - elapsed) / 1000).ceil();
}
