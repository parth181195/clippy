import 'dart:io';

import 'package:path/path.dart' as p;

import '../app/mem.dart' show logLine;
import '../data/settings.dart';
import '../ui/theme_choice.dart';

/// Translucency is decided before the window exists (plan 2b Call 10): the
/// GTK runner asks for an RGBA visual only when this marker sits beside the
/// database ($XDG_CONFIG_HOME/clippy/clippy/translucent), and then passes
/// `--rgba`. So a change applies when Clippy next starts, as in v0.4.2.
void syncTranslucencyMarker(String dbPath, Settings s) {
  final marker = File(p.join(p.dirname(dbPath), 'translucent'));
  try {
    if (wantsTranslucency(s)) {
      if (!marker.existsSync()) marker.writeAsStringSync('1\n');
    } else if (marker.existsSync()) {
      marker.deleteSync();
    }
  } on FileSystemException catch (e) {
    logLine('translucency marker: ${e.message}');
  }
}
