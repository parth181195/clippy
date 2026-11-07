import 'dart:convert';
import 'dart:ui' show Brightness;

import '../data/clip.dart';
import '../data/settings.dart';
import '../ui/theme_choice.dart';
import 'envelope.dart';

/// THEME (P11-21 ~): the resolved mode (Auto follows the OS: oled when
/// dark), and the accent's hex, or null for Bone, so the phone keeps its own.
({String mode, String? accent}) themePayload(Settings s, Brightness platform) {
  final mode = switch (s.theme) {
    'dark' || 'light' || 'oled' => s.theme,
    _ => platform == Brightness.light ? 'light' : 'oled',
  };
  final c = accentColour(s);
  final accent = c == null ? null : '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';
  return (mode: mode, accent: accent);
}

/// A CLIP_NEW for a clip's content (P11-12): inlined up to [inlineLimit]
/// bytes, or whatever [inlineAll] says (Send sends any size).
Envelope clipNew(({ContentType type, String mime, List<int> content, String hash, String preview}) c,
        {bool inlineAll = false}) =>
    Envelope('clipboard', 'CLIP_NEW', {
      'kind': c.type.dbName,
      'mime': c.mime,
      'preview': c.preview.length > 280 ? c.preview.substring(0, 280) : c.preview,
      'hash': c.hash,
      if (inlineAll || c.content.length <= inlineLimit) 'content_inline': base64.encode(c.content),
    });

/// An incoming CLIP_NEW's clip, or null when it isn't one v0.4.2 would keep:
/// one of the five kinds, inlined, valid base64.
({ContentType type, String mime, List<int> content, String preview})? incomingClip(Envelope e) {
  final p = e.payload;
  const kinds = {'text', 'link', 'code', 'color', 'emoji'};
  final kind = p['kind'], inline = p['content_inline'];
  if (kind is! String || !kinds.contains(kind) || inline is! String || inline.isEmpty) return null;
  final List<int> bytes;
  try {
    bytes = base64.decode(inline);
  } on FormatException {
    return null;
  }
  final preview = p['preview'] is String && (p['preview'] as String).isNotEmpty
      ? p['preview'] as String
      : utf8.decode(bytes.length > 1120 ? bytes.sublist(0, 1120) : bytes, allowMalformed: true);
  return (
    type: ContentType.fromDb(kind),
    mime: p['mime'] is String && (p['mime'] as String).isNotEmpty ? p['mime'] as String : 'text/plain',
    content: bytes,
    preview: preview.length > 280 ? preview.substring(0, 280) : preview,
  );
}
