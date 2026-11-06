/// Command-line flags.
class AppArgs {
  const AppArgs({required this.hidden, this.memSelftest, this.clipboardProbe = false});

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
    );
  }
}
