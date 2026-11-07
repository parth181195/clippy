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

  test('--sync-probe and --sync-host run only isolated', () {
    for (final argv in [
      ['--sync-probe', '/tmp/p'],
      ['--sync-host', '127.0.0.1'],
    ]) {
      final a = AppArgs.parse(argv);
      expect(testFlagGuard(a, const {}), 2, reason: '$argv');
      expect(testFlagGuard(a, const {'CLIPPY_ISOLATED': '1'}), isNull);
    }
    final a = AppArgs.parse(['--sync-probe', '/tmp/p', '--sync-host', '127.0.0.1']);
    expect((a.syncProbe, a.syncHost), ('/tmp/p', '127.0.0.1'));
  });

  test('--shot-render runs only isolated', () {
    final a = AppArgs.parse(['--shot-render', '/tmp/r']);
    expect((a.shotRender, testFlagGuard(a, const {})), ('/tmp/r', 2));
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

  test('--shot-render and --shot-probe run only isolated (plan 6)', () {
    for (final argv in [
      ['--shot-render', '/tmp/r'],
      ['--shot-probe', '/tmp/p'],
      ['--upgrade-probe', '/tmp/u'],
    ]) {
      final a = AppArgs.parse(argv);
      expect(testFlagGuard(a, const {}), 2, reason: '$argv');
      expect(testFlagGuard(a, const {'CLIPPY_ISOLATED': '1'}), isNull, reason: '$argv');
    }
    expect(AppArgs.parse(['--shot-probe', '/tmp/p']).shotProbe, '/tmp/p');
  });
}
