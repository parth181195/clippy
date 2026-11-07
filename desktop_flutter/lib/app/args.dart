/// Command-line flags.
class AppArgs {
  const AppArgs(
      {required this.hidden,
      this.memSelftest,
      this.clipboardProbe = false,
      this.rgba = false,
      this.codesProbe,
      this.syncProbe,
      this.syncHost,
      this.shotRender,
      this.shotProbe,
      this.upgradeProbe});

  /// `--rgba`: added by the runner when the window got an RGBA visual, so the
  /// panel can be translucent (plan 2b Call 10).
  final bool rgba;

  /// `--hidden`: start without showing the panel (autostart).
  final bool hidden;

  /// `--mem-selftest <fixtures-dir>`: the memory harness (test only).
  final String? memSelftest;

  /// `--clipboard-probe`: print clipboard changes and reads (test only).
  final bool clipboardProbe;

  /// `--codes-probe <dir>`: import, decrypt and paste a code (test only,
  /// tool/it/codes.sh).
  final String? codesProbe;

  /// `--sync-probe <dir>`: tool/it/sync.sh's commands, read from `<dir>/cmd`
  /// (test only). `--sync-host <ip>`: the QR's address (test only: loopback
  /// in the private network).
  final String? syncProbe, syncHost;

  /// `--shot-render <dir>`: renders `<dir>/jobs.json` natively, no window
  /// (test only; tool/it/shot-render.sh).
  final String? shotRender;

  /// `--shot-probe <dir>`: runs `<dir>/steps` in each editor that opens
  /// (test only; tool/it/screenshot.sh).
  final String? shotProbe;

  /// `--upgrade-probe <dir>`: what 0.5 makes of a v0.4.2 profile (test only;
  /// tool/it/upgrade.sh).
  final String? upgradeProbe;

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
      codesProbe: after('--codes-probe'),
      syncProbe: after('--sync-probe'),
      syncHost: after('--sync-host'),
      shotRender: after('--shot-render'),
      shotProbe: after('--shot-probe'),
      upgradeProbe: after('--upgrade-probe'),
    );
  }
}

/// Test-only flags run only inside tool/it/session.sh (spec §8): returns the
/// exit code to refuse with, or null. Checked before anything else runs, so a
/// refused run never opens a database.
int? testFlagGuard(AppArgs args, Map<String, String> env) {
  final testOnly = args.memSelftest != null ||
      args.clipboardProbe ||
      args.codesProbe != null ||
      args.syncProbe != null ||
      args.syncHost != null ||
      args.shotRender != null ||
      args.shotProbe != null ||
      args.upgradeProbe != null;
  return testOnly && env['CLIPPY_ISOLATED'] != '1' ? 2 : null;
}
