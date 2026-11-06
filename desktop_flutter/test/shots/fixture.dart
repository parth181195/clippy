import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:image/image.dart' as img;

/// The Claude Design sample history (design extract §3.2's order), for shots.
final shotNow = DateTime(2026, 11, 6, 18, 30);

Uint8List _shot(int w, int h, int seed) {
  final im = img.Image(width: w, height: h);
  final r = math.Random(seed);
  img.fill(im, color: img.ColorRgb8(24, 26, 32));
  for (var i = 0; i < 14; i++) {
    final x = r.nextInt(w), y = r.nextInt(h);
    img.fillRect(im, x1: x, y1: y, x2: x + w ~/ 5, y2: y + h ~/ 8,
        color: img.ColorRgb8(60 + r.nextInt(120), 60 + r.nextInt(120), 70 + r.nextInt(150)));
  }
  return Uint8List.fromList(img.encodePng(im));
}

Uint8List _thumb(Uint8List full) {
  final im = img.decodePng(full)!;
  final scale = 320 / math.max(im.width, im.height);
  return Uint8List.fromList(img.encodePng(img.copyResize(im, width: (im.width * scale).round(), height: (im.height * scale).round())));
}

/// Inserts the sample clips; returns their ids in the design's strip order.
List<int> seedShotHistory(ClippyDb db) {
  var minute = 0;
  int add(ContentType type, String text, {String? app, String? device, int ago = 0, String mime = 'text/plain',
      Uint8List? bytes, bool pin = false, bool fav = false}) {
    final content = bytes ?? Uint8List.fromList(utf8.encode(text));
    final id = db.insertClip(type: type, content: content, mime: mime, preview: text, sourceApp: app,
        sourceDeviceName: device, nowMs: shotNow.subtract(Duration(minutes: ago)).millisecondsSinceEpoch - minute++).id;
    if (type == ContentType.image) db.setThumbnail(id, _thumb(content));
    if (pin) db.togglePin(id);
    if (fav) db.toggleFavorite(id);
    return id;
  }

  return [
    add(ContentType.link, 'https://vercel.com/blog/building-an-interactive-3d-event-badge-with-react-three-fiber',
        app: 'google-chrome', pin: true, fav: true),
    add(ContentType.code, 'cargo build --release\n./target/release/clippy --daemon\njournalctl --user -u clippy -f',
        app: 'com.mitchellh.ghostty', ago: 26, pin: true),
    add(ContentType.text,
        'Flutter desktop on GTK · Dart isolates for the clipboard watcher · GJS GNOME Shell extension over D-Bus · '
        'WebSocket + mDNS on the LAN · libsodium sealed boxes for every clip',
        app: 'com.slack.Slack', ago: 13, fav: true),
    add(ContentType.image, 'Screenshot_20261106-181203.png', device: 'Pixel 8', ago: 7, mime: 'image/png',
        bytes: _shot(1080, 2400, 1)),
    add(ContentType.image, 'Image 1280×400', app: 'org.gnome.Screenshot', ago: 18, mime: 'image/png',
        bytes: _shot(1280, 400, 2)),
    add(ContentType.color, '#E95678', app: 'com.figma.Desktop', ago: 34),
    add(ContentType.link, 'https://github.com/parth181195/clippy', app: 'com.mitchellh.ghostty', ago: 60),
    add(ContentType.emoji, '🫠', app: 'com.slack.Slack', ago: 120),
    add(ContentType.file, 'IMG_20261106_183616.jpg', device: 'Pixel 8', ago: 130, mime: 'image/jpeg',
        bytes: Uint8List(3565158)),
    add(ContentType.code, '{\n  "name": "clippy",\n  "version": "0.5.0",\n  "private": true\n}', app: 'code', ago: 180),
    add(ContentType.text, 'Remember to update the screenshots in the README before the release.', ago: 60 * 26),
    add(ContentType.file, 'clippy_0.4.2_amd64.deb', ago: 60 * 50, mime: 'application/vnd.debian.binary-package',
        bytes: Uint8List(14890000)),
    add(ContentType.color, '#4F6E96', app: 'org.gnome.Nautilus', ago: 60 * 75),
  ];
}
