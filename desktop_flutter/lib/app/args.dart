/// Command-line flags.
class AppArgs {
  const AppArgs({required this.hidden, this.memSelftest, this.clipboardProbe = false, this.rgba = false});

  /// `--rgba`: added by the runner when the window got an RGBA visual, so the
  /// panel can be translucent (plan 2b Call 10).
  final bool rgba;

  /// `--hidden`: start without showing the panel (autostart).
  final bool hidden;

  /// `--mem-selftest <fixtures-dir>`: the memory harness (test only).
  final String? memSelftest;

  /// `--clipboard-probe`: print clipboard changes and reads (test only).
  final bool clipboardProbe;

  static AppArgs parse(List<String> argv) {
    String? after(String flag) {
      final i = argv.indexOf(flag);
      return i >= 0 && i + 1 < argv.length ? argv[i + 1] : null;
    }

    return AppArgs(
      hidden: argv.contains('--hidden'),
      memSelftest: after('--mem-selftest'),
      clipboardProbe: argv.contains('--clipboard-probe'),
      rgba: argv.contains('--rgba'),
    );
  }
}

/// Test-only flags run only inside tool/it/session.sh (spec §8): returns the
/// exit code to refuse with, or null. Checked before anything else runs, so a
/// refused run never opens a database.
int? testFlagGuard(AppArgs args, Map<String, String> env) {
  final testOnly = args.memSelftest != null || args.clipboardProbe;
  return testOnly && env['CLIPPY_ISOLATED'] != '1' ? 2 : null;
}
