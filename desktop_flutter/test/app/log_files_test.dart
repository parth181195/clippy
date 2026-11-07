import 'dart:io';

import 'package:clippy_desktop/app/log_files.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('clippy-logs-'));
  tearDown(() => tmp.deleteSync(recursive: true));
  String read(String f) => File('${tmp.path}/$f').existsSync() ? File('${tmp.path}/$f').readAsStringSync() : '';

  test("lines go to v0.4.2's files by tag, with an ISO time; others to none (PX-26)", () {
    final logs = LogFiles(tmp.path, now: () => DateTime.utc(2026, 11, 7, 10, 11, 12));
    for (final l in [
      'dbus TogglePanel called',
      '[reanchor] bounds 2560x380+0+1060 display=0 source=shell',
      '[gnome-shortcut] toggle → Ctrl+Alt+Shift+V',
      '[sync] listening on 0.0.0.0:43117',
      '[shot] editor 1200x738',
    ]) {
      logs.write(l);
    }
    expect(read('dbus.log'),
        '[2026-11-07T10:11:12.000Z] dbus TogglePanel called\n[2026-11-07T10:11:12.000Z] [reanchor] bounds 2560x380+0+1060 display=0 source=shell\n');
    expect(read('hotkeys.log'), '[2026-11-07T10:11:12.000Z] [gnome-shortcut] toggle → Ctrl+Alt+Shift+V\n');
    expect(read('sync.log'), contains('[sync] listening'));
    expect(tmp.listSync().map((e) => e.path.split('/').last).toSet(), {'dbus.log', 'hotkeys.log', 'sync.log'});
  });

  test('a file over 1 MiB at start keeps its last 256 KiB', () {
    final f = File('${tmp.path}/sync.log')..writeAsBytesSync(List.generate(1536 << 10, (i) => i % 251));
    LogFiles(tmp.path);
    final kept = f.readAsBytesSync();
    expect(kept.length, 256 << 10);
    expect(kept.first, ((1536 << 10) - (256 << 10)) % 251);
  });

  test("a directory that can't be written drops the lines silently", () {
    final logs = LogFiles('${tmp.path}/missing/deeper');
    expect(() => logs.write('dbus Show called'), returnsNormally);
  });

  test('a long session stays bounded too, not only at start', () {
    final logs = LogFiles(tmp.path);
    final line = '[sync] 127.0.0.1: request too large ${'x' * 200}';
    for (var i = 0; i < 6000; i++) {
      logs.write(line);
    }
    expect(File('${tmp.path}/sync.log').lengthSync(), lessThanOrEqualTo(LogFiles.keepOver + 400));
  });
}
