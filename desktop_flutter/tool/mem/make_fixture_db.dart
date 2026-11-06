// Fixture history for the memory harness: 500 clips, 303 of them images.
// Thumbnails are noisy, photo-like 320 px PNGs (the size native code cuts), so
// decode and GPU cost aren't understated by flat colours. Fixed seed.
//
//   dart run tool/mem/make_fixture_db.dart [--legacy] <out.db>
//
// --legacy: every fifth image keeps a full 1920×1080 PNG as its "thumbnail",
// as Electron v0.4.2 stored them (P05-17): the upgrade path, which the app
// re-cuts on first start.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:image/image.dart' as img;

const _words = [
  'the', 'quick', 'brown', 'fox', 'clipboard', 'panel', 'memory', 'flutter', 'native', 'thumbnail',
  'sync', 'phone', 'pairing', 'history', 'search', 'favourite', 'colour', 'link', 'gnome', 'wayland',
];

Uint8List _noisyPng(Random rng, int w, int h) {
  final im = img.Image(width: w, height: h);
  final base = [rng.nextInt(256), rng.nextInt(256), rng.nextInt(256)];
  for (final p in im) {
    final n = rng.nextInt(90) - 45;
    p.setRgb((base[0] + n).clamp(0, 255), (base[1] + n).clamp(0, 255), (base[2] + n).clamp(0, 255));
  }
  for (var c = 0; c < 12; c++) {
    img.fillCircle(im,
        x: rng.nextInt(w), y: rng.nextInt(h), radius: 10 + rng.nextInt(80),
        color: img.ColorRgb8(rng.nextInt(256), rng.nextInt(256), rng.nextInt(256)));
  }
  return img.encodePng(im);
}

/// A 1920×1080 screenshot-like PNG (flat blocks, some noise), ~1 MB.
Uint8List _legacyPng(Random rng) {
  final im = img.Image(width: 1920, height: 1080);
  img.fill(im, color: img.ColorRgb8(rng.nextInt(256), rng.nextInt(256), rng.nextInt(256)));
  for (var b = 0; b < 40; b++) {
    final x = rng.nextInt(1800), y = rng.nextInt(1000);
    img.fillRect(im, x1: x, y1: y, x2: x + 40 + rng.nextInt(400), y2: y + 20 + rng.nextInt(200),
        color: img.ColorRgb8(rng.nextInt(256), rng.nextInt(256), rng.nextInt(256)));
  }
  for (var n = 0; n < 60000; n++) {
    im.setPixelRgb(rng.nextInt(1920), rng.nextInt(1080), rng.nextInt(256), rng.nextInt(256), rng.nextInt(256));
  }
  return img.encodePng(im);
}

void main(List<String> args) {
  final legacy = args.contains('--legacy');
  final paths = args.where((a) => a != '--legacy').toList();
  if (paths.length != 1) {
    stderr.writeln('usage: dart run tool/mem/make_fixture_db.dart [--legacy] <out.db>');
    exit(2);
  }
  final out = File(paths.single);
  if (out.existsSync()) out.deleteSync();
  final db = ClippyDb.open(out.path);
  final rng = Random(7);
  for (var i = 0; i < 500; i++) {
    final now = 1700000000000 + i * 60000;
    // Exactly 303 images, spread evenly.
    final isImage = (i * 303 ~/ 500) != ((i + 1) * 303 ~/ 500);
    if (isImage) {
      final h = const [180, 200, 240, 320][rng.nextInt(4)];
      final png = _noisyPng(rng, 320, h);
      final id = db.insertClip(type: ContentType.image, content: png, mime: 'image/png', preview: 'Image 320×$h', nowMs: now).id;
      db.setThumbnail(id, legacy && i % 5 == 0 ? _legacyPng(rng) : png);
    } else {
      final text = List.generate(4 + rng.nextInt(56), (_) => _words[rng.nextInt(_words.length)]).join(' ');
      db.insertClip(
          type: ContentType.text,
          content: Uint8List.fromList(utf8.encode('$i $text')),
          mime: 'text/plain',
          preview: '$i $text'.substring(0, min(280, '$i $text'.length)),
          nowMs: now);
    }
  }
  db.close();
  stdout.writeln('wrote ${out.path}');
}
