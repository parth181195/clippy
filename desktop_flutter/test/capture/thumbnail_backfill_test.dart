import 'dart:io';
import 'dart:typed_data';

import 'package:clippy_desktop/capture/thumbnail_backfill.dart';
import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

Uint8List png(int w, int h) => Uint8List.fromList(img.encodePng(img.Image(width: w, height: h)));

void main() {
  late Directory tmp;
  late ClippyDb db;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-backfill-');
    db = ClippyDb.open('${tmp.path}/c.db');
  });
  tearDown(() {
    db.close();
    tmp.deleteSync(recursive: true);
  });

  int image(Uint8List thumb, int at) {
    final id = db.insertClip(type: ContentType.image, content: Uint8List.fromList([at]), mime: 'image/png',
        preview: 'Image', nowMs: at).id;
    db.setThumbnail(id, thumb);
    return id;
  }

  // Electron stored the whole image as the "thumbnail"; the first start of
  // the new app re-cuts those natively (final review, Important 4).
  test('re-cuts legacy full-size thumbnails, leaves small ones alone', () async {
    final legacy = image(png(2560, 1440), 1);
    final fine = image(png(320, 180), 2);
    final cut = <int>[];
    final n = await backfillThumbnails(db, (bytes) async {
      cut.add(bytes.length);
      return png(320, 180);
    }, pause: Duration.zero);
    expect(n, 1);
    expect(cut, hasLength(1));
    final sizes = {for (final s in db.thumbnailSizes()) s.id: (s.width, s.height)};
    expect(sizes[legacy], (320, 180));
    expect(sizes[fine], (320, 180));
  });

  test('a thumbnail the native side cannot cut stays as it was', () async {
    final legacy = image(png(1920, 1080), 1);
    expect(await backfillThumbnails(db, (_) async => null, pause: Duration.zero), 0);
    expect(db.thumbnailSizes().single, (id: legacy, width: 1920, height: 1080));
  });

  // Phone images arrive with no thumbnail row; v0.4.2 cards then loaded the
  // full image (P05-17). The backfill cuts one from the content.
  test('an image clip with no thumbnail gets one cut from its content', () async {
    final full = png(1080, 2400);
    final id = db.insertClip(type: ContentType.image, content: full, mime: 'image/png', preview: 'IMG.png', nowMs: 1).id;
    final small = png(144, 320);
    final n = await backfillThumbnails(db, (bytes) async => bytes.length == full.length ? small : null,
        pause: Duration.zero);
    expect(n, 1);
    expect(db.thumbnailFor(id), small);
    expect(db.imageClipsWithoutThumbnail(), isEmpty);
  });
}
