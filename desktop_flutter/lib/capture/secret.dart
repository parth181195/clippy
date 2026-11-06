import 'dart:math' as math;

import '../data/clip.dart';

/// Secret-looking clips are masked behind Ctrl U and never sync (the
/// survey's quick win; brief §4A "Masked secret"; plan 3 Call 4).

final _knownPrefixes = [
  RegExp(r'^gh[pousr]_[A-Za-z0-9]{20,}$'),
  RegExp(r'^github_pat_[A-Za-z0-9_]{20,}$'),
  RegExp(r'^glpat-[A-Za-z0-9_-]{20,}$'),
  RegExp(r'^sk-[A-Za-z0-9_-]{20,}$'),
  RegExp(r'^[sr]k_(live|test)_[A-Za-z0-9]{10,}$'),
  RegExp(r'^xox[abposr]-[A-Za-z0-9-]{10,}$'),
  RegExp(r'^AKIA[0-9A-Z]{16}$'),
  RegExp(r'^AIza[0-9A-Za-z_-]{35}$'),
  RegExp(r'^eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$'), // a JWT
];

final _space = RegExp(r'\s');
final _uuid = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$', caseSensitive: false);
final _hex = RegExp(r'^[0-9a-fA-F]+$');
final _email = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');
final _version = RegExp(r'^v?\d+(\.\d+)+([-+][0-9A-Za-z.+-]*)?$');

/// Whether [text] looks like a password, token or key: a known token shape,
/// a PEM private key, or one random-looking line (16–128 characters, no
/// spaces, at least 3 of lower / upper / digit / symbol, 2 digits or more,
/// and at least 3.5 bits of entropy a character). URLs, paths, e-mail
/// addresses, UUIDs, hex hashes and version numbers never are.
bool looksSecret(String text) {
  if (text.contains('-----BEGIN') && text.contains('PRIVATE KEY-----')) return true;
  final t = text.trim();
  if (t.isEmpty || t.contains(_space)) return false;
  if (_knownPrefixes.any((r) => r.hasMatch(t))) return true;
  if (t.length < 16 || t.length > 128) return false;
  if (t.contains('://') || t.startsWith('www.') || t.startsWith('/') || t.startsWith('~/') || t.startsWith('./')) {
    return false;
  }
  if (_uuid.hasMatch(t) || _hex.hasMatch(t) || _email.hasMatch(t) || _version.hasMatch(t)) return false;
  var lower = 0, upper = 0, digit = 0, symbol = 0;
  for (final r in t.runes) {
    if (r >= 0x61 && r <= 0x7a) {
      lower++;
    } else if (r >= 0x41 && r <= 0x5a) {
      upper++;
    } else if (r >= 0x30 && r <= 0x39) {
      digit++;
    } else {
      symbol++;
    }
  }
  final classes = [lower, upper, digit, symbol].where((n) => n > 0).length;
  return classes >= 3 && digit >= 2 && _entropy(t) >= 3.5;
}

/// Shannon entropy in bits a character.
double _entropy(String s) {
  final counts = <int, int>{};
  for (final r in s.runes) {
    counts[r] = (counts[r] ?? 0) + 1;
  }
  final n = s.runes.length;
  return -counts.values.fold<double>(0, (sum, c) => sum + c / n * math.log(c / n) / math.ln2);
}

/// A clip that's masked in the panel and never syncs: text or code whose
/// content looks like a secret (the preview holds the first 280 characters,
/// enough for any token).
bool isMaskedClip(ClipSummary c) =>
    (c.type == ContentType.text || c.type == ContentType.code) && looksSecret(c.preview);
