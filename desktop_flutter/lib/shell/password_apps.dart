import 'dart:io';

import 'package:path/path.dart' as p;

/// Installed password managers and authenticators, from their .desktop
/// entries (P06-08, PN-11): a port of v0.4.2's lin/password-apps.ts. The app
/// id is the desktop id without ".desktop", what the shell reports as the
/// focused app and so what exclusions match.
final _known = RegExp(
    r'keepass|bitwarden|1password|proton[.-]?pass|me\.proton\.pass|enpass|keeper|dashlane|lastpass|nordpass|passbolt|'
    r'roboform|seahorse|gnome\.secrets|authenticator|ente[._-]?auth|io\.ente\.auth|aegis|otpclient|yubico|keyguard',
    caseSensitive: false);

/// v0.4.2's six directories.
List<String> passwordAppDirs({String? home}) {
  final h = home ?? Platform.environment['HOME'] ?? '';
  return [
    '/usr/share/applications',
    '/usr/local/share/applications',
    '/var/lib/flatpak/exports/share/applications',
    '/var/lib/snapd/desktop/applications',
    p.join(h, '.local/share/applications'),
    p.join(h, '.local/share/flatpak/exports/share/applications'),
  ];
}

typedef PasswordApp = ({String appId, String name});

List<PasswordApp> detectPasswordApps({List<String>? dirs}) {
  final found = <String, String>{};
  for (final dir in dirs ?? passwordAppDirs()) {
    final List<FileSystemEntity> entries;
    try {
      entries = Directory(dir).listSync();
    } on FileSystemException {
      continue;
    }
    for (final e in entries) {
      final f = p.basename(e.path);
      if (!f.endsWith('.desktop') || !_known.hasMatch(f)) continue;
      final appId = f.substring(0, f.length - '.desktop'.length);
      if (found.containsKey(appId)) continue;
      var name = appId;
      try {
        final text = File(e.path).readAsStringSync();
        if (RegExp(r'^NoDisplay=true', multiLine: true).hasMatch(text) &&
            !RegExp(r'^Exec=', multiLine: true).hasMatch(text)) {
          continue;
        }
        final n = RegExp(r'^Name=(.+)$', multiLine: true).firstMatch(text)?[1]?.trim();
        if (n != null && n.isNotEmpty) name = n;
      } on FileSystemException {
        // unreadable: keep the id as its name
      }
      found[appId] = name;
    }
  }
  return [for (final MapEntry(:key, :value) in found.entries) (appId: key, name: value)];
}
