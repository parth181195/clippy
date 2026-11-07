import 'dart:io';

import 'package:clippy_desktop/shot/save_path.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 11, 7, 10, 11, 12);

  test('next to the original: (annotated), then (annotated 2)', () {
    const orig = '/home/u/Pictures/Screenshots/Screenshot From 2026-11-07 10-11-12.png';
    final taken = <String>{};
    String next() => annotatedPath(original: orig, pictures: '/x', now: now, exists: taken.contains);
    final a = next();
    expect(a, '/home/u/Pictures/Screenshots/Screenshot From 2026-11-07 10-11-12 (annotated).png');
    taken.add(a);
    expect(next(), '/home/u/Pictures/Screenshots/Screenshot From 2026-11-07 10-11-12 (annotated 2).png');
  });

  test("no original: GNOME's pattern in Pictures/Screenshots, then (2)", () {
    final taken = <String>{};
    final a = annotatedPath(pictures: '/home/u/Pictures', now: now, exists: taken.contains);
    expect(a, '/home/u/Pictures/Screenshots/Screenshot From 2026-11-07 10-11-12.png');
    taken.add(a);
    expect(annotatedPath(pictures: '/home/u/Pictures', now: now, exists: taken.contains),
        '/home/u/Pictures/Screenshots/Screenshot From 2026-11-07 10-11-12 (2).png');
  });

  test('XDG_PICTURES_DIR is honoured; else ~/Pictures', () {
    final home = Directory.systemTemp.createTempSync('clippy-home-');
    addTearDown(() => home.deleteSync(recursive: true));
    expect(picturesDir({'HOME': home.path}), '${home.path}/Pictures');
    Directory('${home.path}/.config').createSync();
    File('${home.path}/.config/user-dirs.dirs').writeAsStringSync('# comment\nXDG_PICTURES_DIR="\$HOME/Bilder"\n');
    expect(picturesDir({'HOME': home.path}), '${home.path}/Bilder');
  });
}
