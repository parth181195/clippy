/// The FTS5 query for what the person typed: every word a quoted prefix term,
/// so FTS syntax (`"`, `*`, `-`, `NEAR(`, `AND`…) is searched as plain text and
/// can't throw (v0.4.2 passed the text straight to MATCH, P02-04). Words with
/// no letter or digit are dropped, since the tokenizer indexes neither.
String? ftsQuery(String text) {
  final terms = [
    for (final t in text.split(RegExp(r'\s+')))
      if (_word.hasMatch(t)) '"${t.replaceAll('"', '""')}"*',
  ];
  return terms.isEmpty ? null : terms.join(' ');
}

final _word = RegExp(r'[\p{L}\p{N}]', unicode: true);
