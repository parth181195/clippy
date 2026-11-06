import 'dart:io';

import 'package:clippy_desktop/data/settings.dart';
import 'package:clippy_desktop/shell/window_visual.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('clippy-visual-'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('the marker beside the database says whether the next start asks for an RGBA visual', () {
    final db = '${tmp.path}/clippy.db';
    final marker = File('${tmp.path}/translucent');
    syncTranslucencyMarker(db, const Settings(windowTransparent: true, theme: 'dark'));
    expect(marker.existsSync(), true);
    syncTranslucencyMarker(db, const Settings(windowTransparent: true, theme: 'oled'));
    expect(marker.existsSync(), false);
    syncTranslucencyMarker(db, const Settings(windowTransparent: true, theme: 'auto'));
    expect(marker.existsSync(), true);
    syncTranslucencyMarker(db, const Settings(windowTransparent: false, theme: 'light'));
    expect(marker.existsSync(), false);
  });

  test("a directory it can't write to is no error", () {
    expect(() => syncTranslucencyMarker('/proc/nope/clippy.db', const Settings()), returnsNormally);
  });
}
