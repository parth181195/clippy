import 'dart:io';

import 'package:clippy_desktop/app/autostart.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('clippy-autostart-'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('on: clippy.desktop under XDG_CONFIG_HOME starts this binary hidden; off removes it (P14-01)', () {
    final a = Autostart(env: {'XDG_CONFIG_HOME': '${tmp.path}/cfg', 'HOME': '${tmp.path}/home'}, executable: '/opt/clippy/clippy_desktop');
    expect(a.path, '${tmp.path}/cfg/autostart/clippy.desktop');
    a.apply(true);
    final text = File(a.path).readAsStringSync();
    expect(text, contains('Exec=/opt/clippy/clippy_desktop --hidden\n'));
    expect(text, contains('Icon=clippy\n'));
    expect(text, contains('X-GNOME-Autostart-enabled=true\n'));
    expect(File(a.path).statSync().modeString(), 'rw-r--r--');
    a.apply(false);
    expect(File(a.path).existsSync(), false);
    expect(() => a.apply(false), returnsNormally); // already gone
  });

  test('no XDG_CONFIG_HOME: ~/.config; a path with a space is quoted', () {
    final a = Autostart(env: {'HOME': '${tmp.path}/home'}, executable: '/opt/my apps/clippy');
    expect(a.path, '${tmp.path}/home/.config/autostart/clippy.desktop');
    a.apply(true);
    expect(File(a.path).readAsStringSync(), contains('Exec="/opt/my apps/clippy" --hidden\n'));
  });

  test("the desktop entry spec's quoting: \$, quotes and % in a path", () {
    final a = Autostart(env: {'HOME': '${tmp.path}/home'}, executable: '/opt/a\$b "c"/100%/clippy');
    a.apply(true);
    expect(File(a.path).readAsStringSync(), contains('Exec="/opt/a\\\$b \\"c\\"/100%%/clippy" --hidden\n'));
  });
}
