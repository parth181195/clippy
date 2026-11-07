import 'dart:ui';

import 'package:clippy_desktop/shot/editor_layout.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test("Call 8's three cases, exactly", () {
    final a = editorLayout(const Size(2560, 1440), const Rect.fromLTWH(0, 0, 2560, 1440));
    expect((a.scale, a.canvas, a.window), (0.459375, const Size(1176, 661.5), const Rect.fromLTWH(680, 351, 1200, 738)));
    final b = editorLayout(const Size(400, 300), const Rect.fromLTWH(0, 0, 1920, 1080));
    expect((b.scale, b.window.size), (1.0, const Size(640, 376)));
    final c = editorLayout(const Size(1366, 768), const Rect.fromLTWH(0, 0, 1366, 768));
    expect(c.window.size, const Size(1118, 691));
  });

  test('the window fits the monitor; a 300x4000 shot gets 640 x 800', () {
    for (final (shot, mon) in [
      (const Size(5120, 1440), const Rect.fromLTWH(2560, 0, 1920, 1080)),
      (const Size(1, 1), const Rect.fromLTWH(0, 0, 1280, 720)),
      (const Size(300, 4000), const Rect.fromLTWH(0, 0, 2560, 1440)),
    ]) {
      final l = editorLayout(shot, mon);
      expect(mon.contains(l.window.topLeft) && l.window.right <= mon.right && l.window.bottom <= mon.bottom, true,
          reason: '$shot on $mon');
    }
    expect(editorLayout(const Size(300, 4000), const Rect.fromLTWH(0, 0, 2560, 1440)).window.size, const Size(640, 800));
  });
}
