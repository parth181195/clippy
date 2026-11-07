import 'dart:convert';

import 'package:characters/characters.dart';
import 'package:flutter/painting.dart';

import '../ui/oklch.dart';

/// Display helpers for clips: friendly app names, app colours, times, code
/// languages, hosts and sizes. A port of v0.4.2 `renderer/src/lib/clipMeta.ts`
/// where it exists, with Panel v2's wording where the design changed it.

const _appNames = <(String, String)>[
  ('chromium', 'Chromium'),
  ('chrome', 'Chrome'),
  ('firefox', 'Firefox'),
  ('brave', 'Brave'),
  ('ghostty', 'Ghostty'),
  (r'kgx|org\.gnome\.console', 'Console'),
  (r'gnome[.-]terminal|^terminal$', 'Terminal'),
  ('kitty', 'kitty'),
  ('alacritty', 'Alacritty'),
  ('wezterm', 'WezTerm'),
  ('codium', 'VSCodium'),
  (r'^code$|vscode|visual-studio-code', 'VS Code'),
  ('webstorm', 'WebStorm'),
  ('intellij|jetbrains-idea', 'IntelliJ IDEA'),
  (r'^zed$|dev\.zed', 'Zed'),
  ('slack', 'Slack'),
  ('discord', 'Discord'),
  ('telegram', 'Telegram'),
  ('figma', 'Figma'),
  (r'nautilus|org\.gnome\.files', 'Files'),
  ('screenshot', 'Screenshot'),
  ('obsidian', 'Obsidian'),
  ('spotify', 'Spotify'),
  ('thunderbird', 'Thunderbird'),
  ('ente', 'Ente Auth'),
  ('text-editor|gedit', 'Text Editor'),
];
final _appRes = [for (final (re, name) in _appNames) (RegExp(re), name)];

/// "com.mitchellh.ghostty" → "Ghostty"; unknown ids → their last segment,
/// title-cased; window titles as they are, cut at 28 characters (P03-29).
String? friendlyApp(String? app) {
  if (app == null || app.isEmpty) return null;
  final s = app.toLowerCase();
  for (final (re, name) in _appRes) {
    if (re.hasMatch(s)) return name;
  }
  if (RegExp(r'\s').hasMatch(app)) return app.length > 28 ? '${app.substring(0, 27)}…' : app;
  final last = app.split('.').last;
  return last.replaceAll(RegExp('[-_]+'), ' ').replaceAllMapped(RegExp(r'\b\w'), (m) => m[0]!.toUpperCase());
}

/// The band colour of a known app: its icon's colour (design extract §2.1,
/// and v0.4.2's SourceIcon set, P03-30). Other apps get a hashed colour.
const _appColours = <String, Color>{
  'Chrome': Color(0xFF3B6FD8),
  'Chromium': Color(0xFF3B6FD8),
  'Slack': Color(0xFF5B2A5E),
  'Ghostty': Color(0xFF3A3A55),
  'Console': Color(0xFF3A3A55),
  'Terminal': Color(0xFF3A3A55),
  'kitty': Color(0xFF3A3A55),
  'Alacritty': Color(0xFF3A3A55),
  'WezTerm': Color(0xFF3A3A55),
  'Figma': Color(0xFF8A4FD8),
  'Files': Color(0xFF4F6E96),
  'Screenshot': Color(0xFF2E7D6B),
  'VS Code': Color(0xFF2C6FAE),
  'VSCodium': Color(0xFF2C6FAE),
  'Firefox': Color(0xFFE25920),
  'WebStorm': Color(0xFF087CFA),
  'IntelliJ IDEA': Color(0xFF087CFA),
  'Obsidian': Color(0xFF7C3AED),
  'Spotify': Color(0xFF1DB954),
  'Zed': Color(0xFF084CCF),
  'Text Editor': Color(0xFFC9A227),
  'Ente Auth': Color(0xFF8F33D6),
};

/// The letter tile for a source app: its name, initial and colour.
class AppMark {
  const AppMark({required this.name, required this.initial, required this.color});
  final String name;
  final String initial;
  final Color color;
}

AppMark? appMark(String? appId) {
  final name = friendlyApp(appId);
  if (name == null || name.isEmpty) return null;
  final colour = _appColours[name] ?? fromOklch(0.55, 0.12, (_fnv1a(appId!) % 360).toDouble());
  return AppMark(name: name, initial: name.characters.first.toUpperCase(), color: colour);
}

int _fnv1a(String s) {
  var h = 0x811c9dc5;
  for (final b in utf8.encode(s)) {
    h = ((h ^ b) * 0x01000193) & 0xFFFFFFFF;
  }
  return h;
}

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "Just now", "13 min ago", "3 h ago", "Yesterday", "Sun", "28 Oct",
/// "28 Oct 2025": Panel v2's times (P02-20 changed on purpose).
String relativeTime(int createdAtMs, DateTime now) {
  final at = DateTime.fromMillisecondsSinceEpoch(createdAtMs);
  final d = now.difference(at);
  if (d.inSeconds < 60) return 'Just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  final days = DateTime(now.year, now.month, now.day).difference(DateTime(at.year, at.month, at.day)).inDays;
  if (days <= 0) return '${d.inHours} h ago';
  if (days == 1) return 'Yesterday';
  if (days < 7) return _weekdays[at.weekday - 1];
  final date = '${at.day} ${_months[at.month - 1]}';
  return at.year == now.year ? date : '$date ${at.year}';
}

/// The language a code clip shows in its band (v0.4.2 `guessLanguage`,
/// P03-28); null where v0.4.2 said the generic "code".
String? codeLanguage(String code) {
  final src = code.trim();
  bool has(String re, {bool multi = false, bool ci = false}) =>
      RegExp(re, multiLine: multi, caseSensitive: !ci).hasMatch(src);
  if (has(r'^#!.*\b(ba|z)?sh\b') ||
      has(r'^\s*[$#]\s', multi: true) ||
      has(r'^(sudo|cd|ls|cat|grep|curl|echo|export|apt|git|npm|npx|pnpm|yarn|cargo|docker|kubectl|journalctl|systemctl|ssh|make)\b',
          multi: true)) {
    return 'bash';
  }
  if (has(r'^[[{]')) {
    try {
      jsonDecode(src);
      return 'json';
    } on FormatException {
      // not JSON; keep guessing
    }
  }
  if (has(r'^\s*(select|insert\s+into|update\s+\w+\s+set|create\s+(table|index)|delete\s+from)\b', multi: true, ci: true)) {
    return 'sql';
  }
  if (has(r'^\s*<(!doctype|html|div|span|[a-z]+[\s>])', ci: true)) return 'html';
  if (has(r'\b(fn|impl|pub\s+fn|let\s+mut)\b|::\w+|->\s*Result<')) return 'rust';
  if (has(r'^\s*(package\s+\w+|func\s+\w+\()|:=', multi: true)) return 'go';
  if (has(r'^\s*(def\s+\w+\(|from\s+\w+(\.\w+)*\s+import|import\s+\w+$|class\s+\w+(\(.*\))?:)', multi: true)) return 'py';
  if (has(r'\b(interface|type)\s+\w+|:\s*(string|number|boolean|\w+\[\])\b|\w+<\w+>\(')) return 'ts';
  if (has(r'\b(const|let|var|function|import|export|=>|async|await)\b')) return 'js';
  if (has(r'^[\w.#:-]+\s*\{[^}]*:[^}]*;', multi: true)) return 'css';
  if (has(r'^\s*[\w-]+:\s+\S', multi: true) && !has('[;{}]')) return 'yaml';
  return null;
}

/// "https://www.vercel.com/blog/x?y=1" → ("vercel.com", "/blog/x?y=1").
({String domain, String path})? splitUrl(String url) {
  final m = RegExp(r'^[a-z][\w+.-]*://(?:www\.)?([^/?#\s]+)(.*)$', caseSensitive: false).firstMatch(url.trim());
  if (m == null) return null;
  return (domain: m[1]!, path: m[2]!);
}

/// "3.4 MB · JPEG": v0.4.2's size format and the file's kind.
String fileLabel(int bytes, String mime, String name) => '${_bytes(bytes)} · ${_kind(mime, name)}';

/// v0.4.2's size format: B, KB, MB.
String bytesText(int n) => _bytes(n);

String _bytes(int n) {
  if (n < 1024) return '$n B';
  if (n < 1024 * 1024) return '${(n / 1024).toStringAsFixed(n < 10 * 1024 ? 1 : 0)} KB';
  return '${(n / (1024 * 1024)).toStringAsFixed(1)} MB';
}

const _mimeKinds = {
  'image/jpeg': 'JPEG',
  'image/png': 'PNG',
  'image/gif': 'GIF',
  'image/webp': 'WEBP',
  'application/pdf': 'PDF',
  'application/zip': 'ZIP',
  'application/gzip': 'ZIP',
};

String _kind(String mime, String name) {
  final known = _mimeKinds[mime];
  if (known != null) return known;
  final ext = RegExp(r'\.([a-z0-9]{1,6})$', caseSensitive: false).firstMatch(name);
  if (ext != null) return ext[1]!.toUpperCase();
  if (mime.contains('pdf')) return 'PDF';
  if (mime.contains('zip') || mime.contains('gzip')) return 'ZIP';
  return 'FILE';
}

/// Black text on a light fill, white on a dark one: relative luminance
/// above 0.18 (design extract §2.1, colour cards).
Color inkOn(Color fill) => fill.computeLuminance() > 0.18 ? const Color(0xFF000000) : const Color(0xFFFFFFFF);

/// A colour clip's colour: `#rgb`, `#rgba`, `#rrggbb`, `#rrggbbaa`, `rgb()`/
/// `rgba()` and `hsl()`/`hsla()` (P01-07's colour literals). Null otherwise.
Color? parseCssColor(String text) {
  final s = text.trim().toLowerCase();
  final hex = RegExp(r'^#([0-9a-f]{3,8})$').firstMatch(s);
  if (hex != null) {
    var h = hex[1]!;
    if (h.length == 3 || h.length == 4) h = h.split('').map((c) => '$c$c').join();
    if (h.length == 6) return Color(0xFF000000 | int.parse(h, radix: 16));
    if (h.length == 8) {
      final v = int.parse(h, radix: 16);
      return Color(((v & 0xFF) << 24) | (v >> 8));
    }
    return null;
  }
  final fn = RegExp(r'^(rgba?|hsla?)\(([^)]*)\)$').firstMatch(s);
  if (fn == null) return null;
  final parts = fn[2]!.split(RegExp(r'[\s,/]+')).where((p) => p.isNotEmpty).toList();
  if (parts.length < 3) return null;
  double num(String p, double scale) {
    final v = p.endsWith('%') ? double.parse(p.substring(0, p.length - 1)) / 100 * scale : double.parse(p);
    // rgb(1e999 0 0) would round Infinity (final review, M3).
    if (!v.isFinite) throw const FormatException('not finite');
    return v;
  }
  try {
    final alpha = parts.length > 3 ? num(parts[3], 1).clamp(0.0, 1.0) : 1.0;
    if (fn[1]!.startsWith('rgb')) {
      int ch(String p) => num(p, 255).round().clamp(0, 255);
      return Color.fromRGBO(ch(parts[0]), ch(parts[1]), ch(parts[2]), alpha);
    }
    final h = double.parse(parts[0].replaceAll('deg', '')) % 360;
    final sat = num(parts[1], 1).clamp(0.0, 1.0), light = num(parts[2], 1).clamp(0.0, 1.0);
    return HSLColor.fromAHSL(alpha, h, sat, light).toColor();
  } on FormatException {
    return null;
  }
}
