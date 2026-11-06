import 'dart:io';

import 'package:clippy_desktop/shell/password_apps.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('clippy-apps-'));
  tearDown(() => tmp.deleteSync(recursive: true));

  Directory dir(String name, Map<String, String> files) {
    final d = Directory('${tmp.path}/$name')..createSync();
    files.forEach((f, text) => File('${d.path}/$f').writeAsStringSync(text));
    return d;
  }

  test("finds known password managers by their .desktop names, with Name= (P06-08, PN-11)", () {
    final a = dir('a', {
      'org.keepassxc.KeePassXC.desktop': '[Desktop Entry]\nName=KeePassXC\nExec=keepassxc\n',
      'org.gnome.TextEditor.desktop': '[Desktop Entry]\nName=Text Editor\nExec=te\n',
      'io.ente.auth.desktop': '[Desktop Entry]\nName=Ente Auth\nExec=ente\n',
      'bitwarden-helper.desktop': '[Desktop Entry]\nNoDisplay=true\nName=helper\n', // hidden, no Exec
    });
    final b = dir('b', {'org.keepassxc.KeePassXC.desktop': '[Desktop Entry]\nName=Other\nExec=x\n'});
    final found = detectPasswordApps(dirs: [a.path, b.path, '${tmp.path}/missing']);
    expect([for (final f in found) '${f.appId}=${f.name}']..sort(),
        ['io.ente.auth=Ente Auth', 'org.keepassxc.KeePassXC=KeePassXC']);
  });

  test("v0.4.2's six directories", () {
    final dirs = passwordAppDirs(home: '/home/u');
    expect(dirs, [
      '/usr/share/applications',
      '/usr/local/share/applications',
      '/var/lib/flatpak/exports/share/applications',
      '/var/lib/snapd/desktop/applications',
      '/home/u/.local/share/applications',
      '/home/u/.local/share/flatpak/exports/share/applications',
    ]);
  });
}
