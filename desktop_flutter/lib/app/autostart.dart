import 'dart:io';

import 'package:path/path.dart' as p;

/// "Launch at login" (P14-01, plan 7 Call 3): `clippy.desktop` in the XDG
/// autostart folder, starting this binary hidden. Rewritten at every launch
/// while on (a moved or upgraded binary stays right), removed when off.
class Autostart {
  Autostart({required Map<String, String> env, required this.executable})
      : path = p.join(env['XDG_CONFIG_HOME'] ?? p.join(env['HOME'] ?? '/', '.config'), 'autostart', 'clippy.desktop');

  final String executable;
  final String path;

  /// The desktop entry spec's quoting: reserved characters quote the
  /// argument, and inside quotes `"`, `` ` ``, `$` and `\\` are escaped; `%`
  /// is doubled everywhere (it starts a field code).
  static String _quoted(String s) {
    final arg = s.replaceAll('%', '%%');
    if (!RegExp(r'''[\s"'\\><~|&;$*?#()`]''').hasMatch(arg)) return arg;
    return '"${arg.replaceAllMapped(RegExp(r'["`$\\]'), (m) => '\\${m[0]}')}"';
  }

  String get entry => '[Desktop Entry]\n'
      'Type=Application\n'
      'Name=Clippy\n'
      'Comment=Clipboard manager\n'
      'Exec=${_quoted(executable)} --hidden\n'
      'Icon=clippy\n'
      'X-GNOME-Autostart-enabled=true\n'
      'Terminal=false\n'
      'NoDisplay=false\n';

  /// Never throws: a folder that can't be written leaves things as they are.
  void apply(bool on) {
    try {
      final f = File(path);
      if (on) {
        f.parent.createSync(recursive: true);
        f.writeAsStringSync(entry, flush: true);
        Process.runSync('chmod', ['0644', path]);
      } else if (f.existsSync()) {
        f.deleteSync();
      }
    } on FileSystemException {
      // not fatal
    }
  }
}
