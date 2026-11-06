import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../data/clippy_db.dart';

/// A clip's thumbnail (≤ 320 px), read from the database only when it is
/// decoded. Keyed by clip id, so the image cache holds one decoded copy per
/// clip and size (spec §5.5). Full-size images never decode in Dart.
class ClipThumbnail extends ImageProvider<ClipThumbnail> {
  const ClipThumbnail(this.db, this.id);
  final ClippyDb db;
  final int id;

  @override
  Future<ClipThumbnail> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(ClipThumbnail key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _codec(decode), scale: 1.0);

  Future<ui.Codec> _codec(ImageDecoderCallback decode) async {
    final bytes = db.thumbnailFor(id);
    if (bytes == null) throw StateError('clip $id has no thumbnail');
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }

  @override
  bool operator ==(Object other) => other is ClipThumbnail && identical(other.db, db) && other.id == id;
  @override
  int get hashCode => Object.hash(identityHashCode(db), id);
}

/// The thumbnail decoded to fit [width] × [height] logical px at [dpr].
ResizeImage clipThumbnail(ClippyDb db, int id, double width, double height, double dpr) => ResizeImage(
      ClipThumbnail(db, id),
      width: (width * dpr).round(),
      height: (height * dpr).round(),
      policy: ResizeImagePolicy.fit,
    );
