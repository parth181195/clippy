import 'package:clippy_desktop/capture/detect.dart';
import 'package:clippy_desktop/data/clip.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the v0.4.2 detect.ts cases', () {
    expect(detectText('https://example.com/a', null), ContentType.link);
    expect(detectText('#E95678', null), ContentType.color);
    expect(detectText('rgb(1, 2, 3)', null), ContentType.color);
    expect(detectText('🎉🎉', null), ContentType.emoji);
    expect(detectText('ls -la', 'kitty'), ContentType.code);
    expect(detectText('a\nfunction x() {}', null), ContentType.code);
    expect(detectText('hello world', null), ContentType.text);
  });

  test('edges that detect.ts also decides', () {
    expect(detectText('see https://example.com', null), ContentType.text); // whitespace: not a link
    expect(detectText('   ', null), ContentType.text);
    expect(detectText('1 2 3', null), ContentType.text); // digits are not emoji
    expect(detectText('{ single line }', null), ContentType.text); // hints count only on multi-line
    expect(detectText('x', 'Code'), ContentType.code); // app ids compare lower-case
  });
}
