import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/panel/strip.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  late Directory tmp;
  late ClippyDb db;

  setUp(() {
    // The image cache outlives a test: start each from empty.
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    tmp = Directory.systemTemp.createTempSync('clippy-strip-');
    db = ClippyDb.open('${tmp.path}/c.db');
  });
  tearDown(() {
    db.close();
    tmp.deleteSync(recursive: true);
  });

  Widget host(Widget child) => MaterialApp(home: Scaffold(body: SizedBox(width: 1200, height: 380, child: child)));

  testWidgets('Enter pastes the selected clip', (t) async {
    for (var i = 0; i < 3; i++) {
      db.insertClip(type: ContentType.text, content: utf8.encode('c$i'), mime: 'text/plain', preview: 'c$i', nowMs: i);
    }
    final pasted = <(int, bool)>[];
    await t.pumpWidget(host(CardsStrip(db: db, onPaste: (id, {shift = false}) => pasted.add((id, shift)))));
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    // Newest first: c2, c1, c0. One step right selects c1.
    expect(pasted, [(db.listClips()[1].id, false)]);
  });

  testWidgets('strip decodes a 2560×1440 legacy thumbnail at card width', (t) async {
    t.view.devicePixelRatio = 1.0; // the budget below is for a 1x screen
    addTearDown(t.view.reset);
    // Electron stored the whole image as the "thumbnail".
    final png = await t.runAsync(() async => img.encodePng(img.Image(width: 2560, height: 1440)));
    final id = db
        .insertClip(type: ContentType.image, content: Uint8List.fromList(png!), mime: 'image/png', preview: 'Image', nowMs: 1)
        .id;
    db.setThumbnail(id, Uint8List.fromList(png));
    await t.pumpWidget(host(CardsStrip(db: db, onPaste: (_, {shift = false}) {})));
    await t.runAsync(() async {
      for (var i = 0; i < 50 && PaintingBinding.instance.imageCache.currentSize == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    });
    await t.pump();
    final bytes = PaintingBinding.instance.imageCache.currentSizeBytes;
    expect(bytes, greaterThan(0));
    expect(bytes, lessThanOrEqualTo(240 * 135 * 4 * 2));
  });

  // A legacy full-page screenshot: width alone would decode 240×1250.
  testWidgets('a very tall legacy thumbnail decodes within the card', (t) async {
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    final png = await t.runAsync(() async => img.encodePng(img.Image(width: 1920, height: 10000)));
    final id = db
        .insertClip(type: ContentType.image, content: Uint8List.fromList(png!), mime: 'image/png', preview: 'Image', nowMs: 1)
        .id;
    db.setThumbnail(id, Uint8List.fromList(png));
    await t.pumpWidget(host(CardsStrip(db: db, onPaste: (_, {shift = false}) {})));
    await t.runAsync(() async {
      for (var i = 0; i < 100 && PaintingBinding.instance.imageCache.currentSize == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    });
    await t.pump();
    final bytes = PaintingBinding.instance.imageCache.currentSizeBytes;
    expect(bytes, greaterThan(0));
    expect(bytes, lessThanOrEqualTo(240 * 340 * 4));
  });
}
