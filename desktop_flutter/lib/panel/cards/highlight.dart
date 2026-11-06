import 'package:characters/characters.dart';
import 'package:flutter/painting.dart';

/// Search matches marked in place (design extract §3.5 S1): each query word
/// where it starts a word in [text], case-insensitively, as the FTS prefix
/// search finds them. Ranges snap to grapheme clusters, so a highlight never
/// splits an emoji sequence or a combined character (Review Focus 5).
List<InlineSpan> highlight(String text, String query, TextStyle base, TextStyle match) {
  final terms = [for (final t in query.split(RegExp(r'\s+'))) if (t.isNotEmpty) t];
  if (terms.isEmpty || text.isEmpty) return [TextSpan(text: text, style: base)];
  final ranges = <(int, int)>[];
  for (final term in terms) {
    final re = RegExp('(?<![\\p{L}\\p{N}])${RegExp.escape(term)}', caseSensitive: false, unicode: true);
    for (final m in re.allMatches(text)) {
      if (m.end > m.start) ranges.add((m.start, m.end));
    }
  }
  if (ranges.isEmpty) return [TextSpan(text: text, style: base)];
  final bounds = <int>[0];
  var o = 0;
  for (final g in text.characters) {
    o += g.length;
    bounds.add(o);
  }
  int down(int i) => bounds.lastWhere((b) => b <= i);
  int up(int i) => bounds.firstWhere((b) => b >= i);
  final snapped = [for (final (s, e) in ranges) (down(s), up(e))]..sort((a, b) => a.$1.compareTo(b.$1));
  final merged = <(int, int)>[];
  for (final r in snapped) {
    if (merged.isNotEmpty && r.$1 <= merged.last.$2) {
      final last = merged.removeLast();
      merged.add((last.$1, r.$2 > last.$2 ? r.$2 : last.$2));
    } else {
      merged.add(r);
    }
  }
  final spans = <InlineSpan>[];
  var at = 0;
  for (final (s, e) in merged) {
    if (s > at) spans.add(TextSpan(text: text.substring(at, s), style: base));
    spans.add(TextSpan(text: text.substring(s, e), style: match));
    at = e;
  }
  if (at < text.length) spans.add(TextSpan(text: text.substring(at), style: base));
  return spans;
}
