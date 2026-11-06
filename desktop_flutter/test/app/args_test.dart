import 'package:clippy_desktop/app/args.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses --hidden and --mem-selftest', () {
    final a = AppArgs.parse(['--hidden', '--mem-selftest', '/tmp/fx']);
    expect(a.hidden, isTrue);
    expect(a.memSelftest, '/tmp/fx');
  });

  test('mem-selftest refuses outside the harness', () {
    final a = AppArgs.parse(['--mem-selftest', '/tmp/fx']);
    expect(testFlagGuard(a, const {}), 2);
    expect(testFlagGuard(a, const {'CLIPPY_ISOLATED': '1'}), isNull);
    expect(testFlagGuard(AppArgs.parse(['--hidden']), const {}), isNull);
  });

  test('--codes-probe takes a directory and runs only isolated', () {
    final a = AppArgs.parse(['--hidden', '--codes-probe', '/tmp/x']);
    expect(a.codesProbe, '/tmp/x');
    expect(testFlagGuard(a, const {}), 2);
    expect(testFlagGuard(a, const {'CLIPPY_ISOLATED': '1'}), isNull);
  });

  test('parses --clipboard-probe', () {
    expect(AppArgs.parse(['--clipboard-probe']).clipboardProbe, isTrue);
    expect(AppArgs.parse([]).clipboardProbe, isFalse);
  });

  test('--rgba: the runner got the window an RGBA visual (plan 2b Call 10)', () {
    expect(AppArgs.parse(['--hidden', '--rgba']).rgba, true);
    expect(AppArgs.parse(['--hidden']).rgba, false);
  });
}
