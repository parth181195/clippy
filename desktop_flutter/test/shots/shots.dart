import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Visual shots with the real fonts: widget tests draw text in a test font,
/// so these load Ubuntu Sans and Ubuntu Sans Mono from fontconfig, render a
/// widget and write `build/shots/<name>.png` to compare with the Claude Design
/// frames. They run only with CLIPPY_SHOTS=1:
///   CLIPPY_SHOTS=1 flutter test test/shots
final shotsSkip = Platform.environment['CLIPPY_SHOTS'] == null ? 'set CLIPPY_SHOTS=1 to render shots' : null;

/// `flutter test` points fontconfig at its own test fonts, so the system's
/// are looked up with a clean environment. DejaVu Sans stands in for
/// fontconfig's per-glyph fallback (arrows like ↵) as `sans-serif`.
Future<void> loadSystemFonts() async {
  for (final (family, match) in [
    ('Ubuntu Sans', 'Ubuntu Sans'),
    ('Ubuntu Sans Mono', 'Ubuntu Sans Mono'),
    ('Adwaita Sans', 'Adwaita Sans'),
    ('sans-serif', 'DejaVu Sans'),
    ('monospace', 'DejaVu Sans Mono'),
    ('Noto Color Emoji', 'Noto Color Emoji'),
  ]) {
    final r = await Process.run('fc-match', ['-f', '%{file}', match],
        includeParentEnvironment: false, environment: {'PATH': Platform.environment['PATH'] ?? '/usr/bin'});
    final path = (r.stdout as String).trim();
    if (path.isEmpty || !File(path).existsSync()) continue;
    final bytes = File(path).readAsBytesSync();
    await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  }
}

Future<void> shoot(WidgetTester t, Widget w, Size size, String name, {Future<void> Function()? settle}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final key = GlobalKey();
  await t.pumpWidget(RepaintBoundary(key: key, child: w));
  if (settle != null) await settle();
  await t.pump(const Duration(milliseconds: 300));
  await t.runAsync(() async {
    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage();
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    File('build/shots/$name.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(png!.buffer.asUint8List());
  });
}
