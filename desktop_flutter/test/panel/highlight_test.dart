import 'package:clippy_desktop/panel/cards/highlight.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

const base = TextStyle(fontSize: 10);
const match = TextStyle(fontSize: 10, fontWeight: FontWeight.w700);

List<String> marked(List<InlineSpan> spans) =>
    [for (final s in spans.cast<TextSpan>()) if (identical(s.style, match)) s.text!];

void main() {
  test('every word-start occurrence of a term is marked, case-insensitively', () {
    final spans = highlight('react three fiber, React', 'React', base, match);
    expect(marked(spans), ['react', 'React']);
    expect(spans.cast<TextSpan>().map((s) => s.text).join(), 'react three fiber, React');
  });

  test('matches must start a word, like the FTS prefix search', () {
    expect(marked(highlight('preact react', 'react', base, match)), ['react']);
  });

  test('several terms each mark their matches', () {
    expect(marked(highlight('vercel blog badge', 'blog badge', base, match)), ['blog', 'badge']);
  });

  test('an empty query returns one plain span', () {
    final spans = highlight('anything', '  ', base, match);
    expect(spans, hasLength(1));
    expect((spans.single as TextSpan).text, 'anything');
  });

  // Review Focus 5: a highlight never splits a grapheme cluster.
  test('a ZWJ family emoji is marked whole', () {
    expect(marked(highlight('a 👨‍👩‍👧 b', '👨', base, match)), ['👨‍👩‍👧']);
  });

  test('RTL text is marked on its own boundaries', () {
    expect(marked(highlight('שלום עולם', 'עו', base, match)), ['עו']);
  });
}
