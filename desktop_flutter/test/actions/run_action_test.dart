import 'dart:io';

import 'package:clippy_desktop/actions/run_action.dart';
import 'package:clippy_desktop/data/clip.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('runs the command with the content as the last argument, no shell (PX-15)', () async {
    final seen = <List<String>>[];
    final run = runAction(run: (cmd, args, timeout) async {
      seen.add([cmd, ...args, '${timeout.inSeconds}s']);
      return null;
    });
    final r = await run(const ClipAction(id: 2, label: 'Say', kind: 'run_command', command: 'echo', args: ['-n']),
        'a; rm -rf ~');
    expect(r, isA<ActionOk>());
    expect(seen, [
      ['echo', '-n', 'a; rm -rf ~', '5s'],
    ]);
  });

  test('open_url calls xdg-open with the URL (PX-16)', () async {
    final seen = <List<String>>[];
    await runAction(run: (cmd, args, _) async {
      seen.add([cmd, ...args]);
      return null;
    })(const ClipAction(id: 1, label: 'Open in browser', kind: 'open_url'), 'https://react.dev');
    expect(seen, [
      ['xdg-open', 'https://react.dev'],
    ]);
  });

  test('a failure comes back with its message', () async {
    final r = await runAction(run: (_, _, _) async => 'exited with code 2')(
        const ClipAction(id: 2, label: 'x', kind: 'run_command', command: 'false'), 'c');
    expect((r as ActionFailed).message, 'exited with code 2');
  });

  test('a command that outlives 5 s fails with "timed out"', () async {
    final r = await runCommand('sleep', ['10'], const Duration(milliseconds: 200));
    expect(r, 'timed out');
  });

  test('a missing command fails, and a real one succeeds', () async {
    expect(await runCommand('clippy-no-such-command', const [], const Duration(seconds: 2)), isNotNull);
    expect(await runCommand('true', const [], const Duration(seconds: 2)), isNull);
  });

  test('a run_command action without a command is unsupported', () async {
    final r = await runAction(run: (_, _, _) async => null)(
        const ClipAction(id: 3, label: 'x', kind: 'run_command'), 'c');
    expect((r as ActionFailed).message, 'unsupported action');
  }, skip: !Platform.isLinux);

  // Plan 2a deferred minor: non-UTF-8 stderr must still say why it failed.
  test('a failure with non-UTF-8 stderr still reports a message', () async {
    final r = await runCommand('sh', ['-c', r"printf '\377 bad\n' >&2; exit 3"], const Duration(seconds: 2));
    expect(r, isNotNull);
    expect(r, contains('bad'));
  });
}
