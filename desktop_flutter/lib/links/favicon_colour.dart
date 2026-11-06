import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../data/clippy_db.dart';
import '../ui/tokens.dart';

final _cache = <int, Future<Color?>>{};

/// A link's tile colour with previews on (X§3.2.1 "Link, previews on"): the
/// average of its icon's opaque pixels, decoded small, once per clip.
Future<Color?> faviconColour(ClippyDb db, int clipId) => _cache[clipId] ??= _compute(db, clipId);

Future<Color?> _compute(ClippyDb db, int clipId) async {
  final bytes = db.faviconOf(clipId);
  if (bytes == null || bytes.isEmpty) return null;
  try {
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: 16, targetHeight: 16);
    final frame = await codec.getNextFrame();
    final data = await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
    frame.image.dispose();
    codec.dispose();
    if (data == null) return null;
    var r = 0, g = 0, b = 0, n = 0;
    for (var i = 0; i + 3 < data.lengthInBytes; i += 4) {
      if (data.getUint8(i + 3) < 128) continue;
      r += data.getUint8(i);
      g += data.getUint8(i + 1);
      b += data.getUint8(i + 2);
      n++;
    }
    return n == 0 ? null : Color.fromARGB(255, r ~/ n, g ~/ n, b ~/ n);
  } catch (_) {
    return null; // an icon Flutter can't decode keeps the plain tile
  }
}

/// A link's letter tile: the favicon's colour with a white letter when
/// there's one, else [fallback] with [fallbackInk].
class FaviconTile extends StatelessWidget {
  const FaviconTile({super.key, required this.db, required this.clipId, required this.hasFavicon, required this.letter,
      required this.size, required this.fallback, required this.fallbackInk, this.radius = 4, this.fontSize = 14});
  final ClippyDb db;
  final int clipId;
  final bool hasFavicon;
  final String letter;
  final double size, radius, fontSize;
  final Color fallback, fallbackInk;

  @override
  Widget build(BuildContext context) => FutureBuilder<Color?>(
        future: hasFavicon ? faviconColour(db, clipId) : null,
        builder: (context, snap) {
          final fill = snap.data;
          return Container(
            key: const ValueKey('link-tile'),
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: fill ?? fallback, borderRadius: BorderRadius.circular(radius)),
            child: Text(letter,
                style: ClippyText.sans(fontSize, weight: FontWeight.w600,
                    color: fill != null ? const Color(0xFFFFFFFF) : fallbackInk)),
          );
        },
      );
}
