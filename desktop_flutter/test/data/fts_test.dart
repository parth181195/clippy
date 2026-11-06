import 'package:clippy_desktop/data/fts.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('an empty query searches nothing', () {
    expect(ftsQuery(''), isNull);
    expect(ftsQuery('   '), isNull);
  });

  test('every word is a quoted prefix term', () {
    expect(ftsQuery('react  three'), '"react"* "three"*');
  });

  test('a double quote inside a word is doubled', () {
    expect(ftsQuery('a"b'), '"a""b"*');
  });

  // v0.4.2 passed the text straight to MATCH, so these threw (P02-04 ⚠).
  test('FTS syntax becomes plain quoted words', () {
    expect(ftsQuery('NEAR('), '"NEAR("*');
    expect(ftsQuery('-x'), '"-x"*');
    expect(ftsQuery('a:b'), '"a:b"*');
    expect(ftsQuery('AND OR NOT'), '"AND"* "OR"* "NOT"*');
  });

  test('words with no letter or digit are dropped', () {
    expect(ftsQuery('^'), isNull);
    expect(ftsQuery('" * ( )'), isNull);
    expect(ftsQuery('react *'), '"react"*');
  });
}
