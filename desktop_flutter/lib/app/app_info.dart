import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'version.dart';

/// About's facts (P14-12), read when About opens, never kept.
class AppInfo {
  const AppInfo({
    required this.version,
    required this.commit,
    required this.runtime,
    required this.shellExtension,
    required this.gnome,
    required this.platform,
    required this.dataDir,
    required this.dbBytes,
    required this.historyCount,
    required this.codesCount,
    required this.codesBackend,
    required this.phones,
  });
  final String version, runtime, platform, dataDir, codesBackend;
  final String? commit, shellExtension, gnome;
  final int dbBytes, historyCount, codesCount;
  final List<({String name, String? appVersion})> phones;
}

/// `Flutter 3.41 · Dart 3.11` from the build's facts and the VM.
String runtimeText({String flutter = flutterVersion, String? dart}) {
  final d = RegExp(r'^(\d+\.\d+)').firstMatch(dart ?? Platform.version)?[1];
  final f = RegExp(r'(\d+\.\d+)').firstMatch(flutter)?[1];
  return [if (f != null) 'Flutter $f', if (d != null) 'Dart $d'].join(' · ');
}

/// The installed extension's version-name: the user's copy, else the system's.
String? shellExtensionVersion(Map<String, String> env) {
  final home = env['HOME'] ?? '/';
  final data = env['XDG_DATA_HOME'] ?? p.join(home, '.local', 'share');
  for (final dir in [p.join(data, 'gnome-shell', 'extensions'), '/usr/share/gnome-shell/extensions']) {
    try {
      final m = jsonDecode(File(p.join(dir, 'clippy@io.clippy', 'metadata.json')).readAsStringSync()) as Map;
      final v = m['version-name'] ?? m['version'];
      if (v != null) return '$v';
    } catch (_) {
      // not there
    }
  }
  return null;
}

/// `50.1` from `gnome-shell --version`; null off GNOME.
Future<String?> gnomeVersion() async {
  try {
    final r = await Process.run('gnome-shell', ['--version']).timeout(const Duration(seconds: 3));
    return RegExp(r'(\d+(?:\.\d+)+)').firstMatch('${r.stdout}')?[1];
  } catch (_) {
    return null;
  }
}

/// The database and its WAL, in bytes.
int dbBytes(String dbPath) {
  var n = 0;
  for (final f in [dbPath, '$dbPath-wal']) {
    try {
      n += File(f).lengthSync();
    } on FileSystemException {
      // no WAL
    }
  }
  return n;
}

/// `/home/me/.config/clippy/clippy` → `~/.config/clippy/clippy`.
String tildePath(String path, String? home) =>
    home != null && home.length > 1 && path.startsWith(home) ? '~${path.substring(home.length)}' : path;
