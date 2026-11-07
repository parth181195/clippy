import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../data/clip.dart';

/// Runs [command] with [args] (no shell) and waits up to [timeout]. Null when
/// it exits 0, else why it didn't.
typedef CommandRunner = Future<String?> Function(String command, List<String> args, Duration timeout);

Future<String?> runCommand(String command, List<String> args, Duration timeout) async {
  try {
    final p = await Process.start(command, args);
    // Lenient: a tool's non-UTF-8 stderr must still explain the failure.
    final err = p.stderr.transform(const Utf8Decoder(allowMalformed: true)).join();
    unawaited(p.stdout.drain<void>());
    final code = await p.exitCode.timeout(timeout, onTimeout: () {
      p.kill();
      return -1;
    });
    if (code == -1) return 'timed out';
    if (code == 0) return null;
    final first = (await err).trim().split('\n').first;
    return first.isEmpty ? 'exited with code $code' : first;
  } on ProcessException catch (e) {
    return e.message.isEmpty ? 'could not run $command' : e.message;
  }
}

sealed class ActionOutcome {
  const ActionOutcome();
}

class ActionOk extends ActionOutcome {
  const ActionOk();
}

class ActionFailed extends ActionOutcome {
  const ActionFailed(this.message);
  final String message;
}

/// Not run yet: [message] asks the person to run it again (plan 8 Call 3).
class ActionAsk extends ActionOutcome {
  const ActionAsk(this.message);
  final String message;
}

typedef ActionRunner = Future<ActionOutcome> Function(ClipAction action, String content);

/// A custom action (v0.4.2 `action:run`, PX-15, PX-16): `open_url` hands the
/// content to xdg-open; `run_command` runs its command with the clip content
/// as the last argument. No shell, 5 s at most.
ActionRunner runAction({CommandRunner? run}) {
  final r = run ?? runCommand;
  const timeout = Duration(seconds: 5);
  return (action, content) async {
    final String? error = switch (action.kind) {
      'open_url' => await r('xdg-open', [content], timeout),
      'run_command' when action.command != null => await r(action.command!, [...action.args, content], timeout),
      _ => 'unsupported action',
    };
    return error == null ? const ActionOk() : ActionFailed(error);
  };
}
