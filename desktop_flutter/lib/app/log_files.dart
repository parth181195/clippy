import 'dart:io';

import 'package:path/path.dart' as p;

/// v0.4.2's log files (PX-26), in the database's directory: `dbus.log` (D-Bus
/// calls and each panel re-anchor), `hotkeys.log` (GNOME shortcut edits),
/// `sync.log` (transport, mDNS, service). Other lines go to stderr only.
/// Logs never carry clip content (spec §5.5); nothing here adds any.
class LogFiles {
  LogFiles(this.dir, {DateTime Function()? now}) : _now = now ?? DateTime.now {
    for (final f in const ['dbus.log', 'hotkeys.log', 'sync.log']) {
      _trim(p.join(dir, f));
    }
  }

  final String dir;
  final DateTime Function() _now;

  /// Set once the database's directory exists (main).
  static LogFiles? current;

  static const keepOver = 1 << 20, keep = 256 << 10;

  /// Which file a line belongs to, or null.
  static String? fileFor(String line) {
    if (line.startsWith('dbus ') || line.startsWith('[reanchor]')) return 'dbus.log';
    if (line.startsWith('[gnome-shortcut]')) return 'hotkeys.log';
    if (line.startsWith('[sync]')) return 'sync.log';
    return null;
  }

  final _sizes = <String, int>{};

  void write(String line) {
    final f = fileFor(line);
    if (f == null) return;
    final path = p.join(dir, f);
    try {
      final text = '[${_now().toUtc().toIso8601String()}] $line\n';
      File(path).writeAsStringSync(text, mode: FileMode.append);
      // Bounded during a long session too, not only at start (plan 7 final
      // review: a stranger's oversized requests each log a line).
      final size = (_sizes[f] ??= File(path).lengthSync()) + text.length;
      _sizes[f] = size;
      if (size > keepOver) {
        _trim(path);
        _sizes.remove(f);
      }
    } on FileSystemException {
      // a log that can't be written is dropped, never an error
    }
  }

  /// Over 1 MiB at start: the last 256 KiB are kept.
  static void _trim(String path) {
    try {
      final f = File(path);
      if (!f.existsSync() || f.lengthSync() <= keepOver) return;
      final r = f.openSync();
      try {
        r.setPositionSync(f.lengthSync() - keep);
        final tail = r.readSync(keep);
        r.closeSync();
        f.writeAsBytesSync(tail, flush: true);
      } catch (_) {
        r.closeSync();
      }
    } on FileSystemException {
      // left as it is
    }
  }
}
