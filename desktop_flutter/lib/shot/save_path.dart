import 'dart:io';

import 'package:path/path.dart' as p;

String _two(int n) => n.toString().padLeft(2, '0');

/// Where Ctrl S saves (plan 6 Call 6): next to GNOME's [original] as
/// "`<stem>` (annotated).png", "(annotated 2)", …; with no original, GNOME’s
/// own pattern in `<Pictures>/Screenshots`, then " (2)", ….
String annotatedPath({String? original, required String pictures, required DateTime now, required bool Function(String) exists}) {
  if (original != null) {
    final dir = p.dirname(original), stem = p.basenameWithoutExtension(original);
    for (var n = 1;; n++) {
      final path = p.join(dir, '$stem (annotated${n == 1 ? '' : ' $n'}).png');
      if (!exists(path)) return path;
    }
  }
  final stem = 'Screenshot From ${now.year}-${_two(now.month)}-${_two(now.day)} '
      '${_two(now.hour)}-${_two(now.minute)}-${_two(now.second)}';
  final dir = p.join(pictures, 'Screenshots');
  for (var n = 1;; n++) {
    final path = p.join(dir, '$stem${n == 1 ? '' : ' ($n)'}.png');
    if (!exists(path)) return path;
  }
}

/// The Pictures folder: `XDG_PICTURES_DIR` from user-dirs.dirs, else
/// `$HOME/Pictures`.
String picturesDir(Map<String, String> env) {
  final home = env['HOME'] ?? '/';
  final config = env['XDG_CONFIG_HOME'] ?? p.join(home, '.config');
  try {
    for (final line in File(p.join(config, 'user-dirs.dirs')).readAsLinesSync()) {
      final m = RegExp(r'^\s*XDG_PICTURES_DIR\s*=\s*"(.*)"\s*$').firstMatch(line);
      if (m != null) return m[1]!.replaceAll(r'$HOME', home);
    }
  } on FileSystemException {
    // no user-dirs.dirs: the default
  }
  return p.join(home, 'Pictures');
}
