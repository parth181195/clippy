import 'package:clippy_desktop/app/args.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses --hidden and --mem-selftest', () {
    final a = AppArgs.parse(['--hidden', '--mem-selftest', '/tmp/fx']);
    expect(a.hidden, isTrue);
    expect(a.memSelftest, '/tmp/fx');
  });

  test('parses --clipboard-probe', () {
    expect(AppArgs.parse(['--clipboard-probe']).clipboardProbe, isTrue);
    expect(AppArgs.parse([]).clipboardProbe, isFalse);
  });
}
