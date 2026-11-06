/// Command-line flags.
class AppArgs {
  const AppArgs({required this.hidden, this.memSelftest});

  /// `--hidden`: start without showing the panel (autostart).
  final bool hidden;

  /// `--mem-selftest <fixtures-dir>`: the memory harness (test only).
  final String? memSelftest;

  static AppArgs parse(List<String> argv) {
    String? after(String flag) {
      final i = argv.indexOf(flag);
      return i >= 0 && i + 1 < argv.length ? argv[i + 1] : null;
    }

    return AppArgs(hidden: argv.contains('--hidden'), memSelftest: after('--mem-selftest'));
  }
}
