import 'dart:convert';

import 'otp.dart';

/// `otpauth://` links (P09-19, P09-20): a port of v0.4.2's
/// electron/totp/otpauth.ts, with Ente's quirks. Messages never include the
/// secret.

/// Ente Auth's per-code metadata, carried in the `codeDisplay` parameter.
class EnteDisplay {
  const EnteDisplay(
      {this.pinned = false, this.trashed = false, this.tags = const [], this.note, this.position, this.iconSrc, this.iconId});
  final bool pinned, trashed;
  final List<String> tags;
  final String? note, iconSrc, iconId;
  final num? position;

  @override
  bool operator ==(Object other) =>
      other is EnteDisplay &&
      other.pinned == pinned &&
      other.trashed == trashed &&
      other.note == note &&
      other.position == position &&
      other.iconSrc == iconSrc &&
      other.iconId == iconId &&
      other.tags.length == tags.length &&
      [for (var i = 0; i < tags.length; i++) other.tags[i] == tags[i]].every((x) => x);

  @override
  int get hashCode => Object.hash(pinned, trashed, note, position, iconSrc, iconId, Object.hashAll(tags));
}

class ParsedOtp extends OtpParams {
  const ParsedOtp(
      {required super.kind,
      required super.secret,
      required super.algorithm,
      required super.digits,
      required super.period,
      required super.counter,
      required this.issuer,
      required this.account,
      this.display});
  final String issuer, account;
  final EnteDisplay? display;
}

class OtpauthError implements Exception {
  const OtpauthError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Percent-decoding that never throws: a stray `%` (as in "100% Corp")
/// keeps the valid escapes around it.
String _safeDecode(String s) {
  try {
    return Uri.decodeComponent(s);
  } catch (_) {
    return s.replaceAllMapped(RegExp(r'(?:%[0-9a-fA-F]{2})+'), (m) {
      try {
        return Uri.decodeComponent(m[0]!);
      } catch (_) {
        return m[0]!;
      }
    });
  }
}

/// Hand-rolled, as v0.4.2's: first occurrence wins, keys are case-blind,
/// `+` is a space.
Map<String, String> _query(String q) {
  final out = <String, String>{};
  for (final part in q.split('&')) {
    if (part.isEmpty) continue;
    final eq = part.indexOf('=');
    final rawKey = eq < 0 ? part : part.substring(0, eq);
    final rawVal = eq < 0 ? '' : part.substring(eq + 1);
    final key = _safeDecode(rawKey.replaceAll('+', ' ')).trim().toLowerCase();
    if (key.isNotEmpty && !out.containsKey(key)) out[key] = _safeDecode(rawVal.replaceAll('+', ' '));
  }
  return out;
}

OtpAlgorithm _algorithm(String? v) {
  // Ente's legacy exports write the Dart enum name, "Algorithm.sha256".
  final a = (v ?? '').trim().toLowerCase().replaceFirst(RegExp(r'^algorithm\.'), '').replaceAll(RegExp(r'[^a-z0-9]'), '');
  if (a.isEmpty || a == 'sha1') return OtpAlgorithm.sha1;
  if (a == 'sha256') return OtpAlgorithm.sha256;
  if (a == 'sha512') return OtpAlgorithm.sha512;
  throw const OtpauthError('Unsupported algorithm (SHA1, SHA256 or SHA512 only).');
}

int? _uint(String? v) {
  final s = (v ?? '').trim();
  return RegExp(r'^\d+$').hasMatch(s) ? int.tryParse(s) : null;
}

/// Old Ente builds glued the period onto the issuer ("Example&period=30").
String _cleanIssuer(String issuer) {
  final m = RegExp(r'&?period=\d+$').firstMatch(issuer);
  if (m != null && m.start > 0 && !RegExp(r'\s').hasMatch(issuer[m.start - 1])) return issuer.substring(0, m.start);
  return issuer;
}

/// An Ente `codeDisplay` object, or null if it isn't one.
EnteDisplay? parseEnteDisplay(Object? v) {
  if (v is! Map) return null;
  String? str(Object? x) => x is String ? x : null;
  final p = v['position'];
  return EnteDisplay(
    pinned: v['pinned'] == true,
    trashed: v['trashed'] == true,
    tags: [for (final t in (v['tags'] is List ? v['tags'] as List : const [])) if (t is String) t],
    note: str(v['note']),
    position: p is num && p.isFinite ? p : null,
    iconSrc: str(v['iconSrc']),
    iconId: str(v['iconID']),
  );
}

EnteDisplay? _codeDisplay(String raw) {
  final attempts = [raw];
  if (RegExp(r'^%7b', caseSensitive: false).hasMatch(raw)) attempts.add(_safeDecode(raw)); // double-encoded
  final m = RegExp(r'^(\{.*\})#', dotAll: true).firstMatch(raw); // a stray '#…' after the JSON
  if (m != null) attempts.add(m[1]!);
  for (final a in attempts) {
    try {
      final d = parseEnteDisplay(jsonDecode(a));
      if (d != null) return d;
    } catch (_) {
      // the next form
    }
  }
  return null;
}

ParsedOtp parseOtpauth(String uri) {
  final s = uri.trim();
  if (!RegExp(r'^otpauth://', caseSensitive: false).hasMatch(s)) throw const OtpauthError('Not an otpauth:// link.');
  // Several links joined into one (a pasted export in a one-line field): the
  // next link would land in this one's fields (final review, M4, I2).
  if (RegExp('otpauth://', caseSensitive: false).allMatches(s).length > 1) {
    throw const OtpauthError('That’s more than one link. To bring in several, use Import (Ctrl Shift O).');
  }
  final rest = s.substring('otpauth://'.length);
  final typeEnd = rest.indexOf(RegExp(r'[/?]'));
  final typeRaw = typeEnd < 0 ? rest : rest.substring(0, typeEnd);
  final afterType = typeEnd < 0 ? '' : rest.substring(typeEnd);
  final q = afterType.indexOf('?');
  final labelRaw = (q < 0 ? afterType : afterType.substring(0, q)).replaceFirst(RegExp(r'^/+'), '');
  final params = _query(q < 0 ? '' : afterType.substring(q + 1));
  final type = _safeDecode(typeRaw).trim().toLowerCase();
  const kinds = {'totp': OtpKind.totp, 'hotp': OtpKind.hotp, 'steam': OtpKind.steam};
  if (!kinds.containsKey(type)) {
    throw OtpauthError(type.isEmpty ? 'The link is missing its code type.' : 'Unsupported code type (totp, hotp or steam).');
  }
  // Decoded first, so "Issuer%3Aaccount" splits too; '+' is literal in a path.
  final label = _safeDecode(labelRaw);
  final colon = label.indexOf(':');
  final labelIssuer = colon < 0 ? '' : label.substring(0, colon).trim();
  final account = (colon < 0 ? label : label.substring(colon + 1)).trim();
  final fromParam = _cleanIssuer((params['issuer'] ?? '').trim());
  final issuer = fromParam.isNotEmpty ? fromParam : labelIssuer;
  final secretRaw = params['secret'];
  if (secretRaw == null || secretRaw.trim().isEmpty) throw const OtpauthError('The link has no secret.');
  final secret = secretRaw.replaceAll(RegExp(r'[\s-]'), '').replaceAll(RegExp(r'=+$'), '').toUpperCase();
  if (!isValidBase32(secret)) throw const OtpauthError('The secret isn’t valid base32.');
  // Ente makes Steam codes for any TOTP issued by "Steam".
  final kind = type == 'totp' && issuer.toLowerCase() == 'steam' ? OtpKind.steam : kinds[type]!;
  final algorithm = _algorithm(params['algorithm']);
  var digits = _uint(params['digits']) ?? 6;
  var period = _uint(params['period']) ?? 0;
  if (period == 0) period = 30;
  if (kind == OtpKind.steam) {
    digits = 5;
    period = 30;
  } else if (digits < 1 || digits > 10) {
    throw OtpauthError('Unsupported number of digits ($digits).');
  }
  final cd = params['codedisplay'];
  return ParsedOtp(
    kind: kind,
    secret: secret,
    algorithm: algorithm,
    digits: digits,
    period: period,
    counter: _uint(params['counter']) ?? 0,
    issuer: issuer,
    account: account,
    display: cd == null || cd.isEmpty ? null : _codeDisplay(cd),
  );
}
