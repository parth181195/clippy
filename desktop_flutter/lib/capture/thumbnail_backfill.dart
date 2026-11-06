import 'dart:async';
import 'dart:typed_data';

import '../data/clippy_db.dart';

/// The longest side a stored thumbnail may have (spec §5.5 rule 1).
const thumbnailMax = 320;

/// Re-cuts thumbnails stored bigger than [thumbnailMax], and cuts one for
/// each image clip that has none (phone images, P05-17), one at a time.
///
/// Electron v0.4.2 stored the whole image as the "thumbnail" (P05-17), so an
/// upgraded history is full of full-size PNGs that every scroll would read
/// and decode. [cut] is the native thumbnailer (the full-size decode happens
/// there, never in Dart); a smaller PNG is still a valid thumbnail if the
/// owner goes back to Electron. Returns how many were cut.
Future<int> backfillThumbnails(
  ClippyDb db,
  Future<Uint8List?> Function(Uint8List png) cut, {
  Duration pause = const Duration(milliseconds: 50),
}) async {
  var done = 0;
  for (final t in db.thumbnailSizes()) {
    if (t.width <= thumbnailMax && t.height <= thumbnailMax) continue;
    final full = db.thumbnailFor(t.id);
    if (full == null) continue;
    final small = await cut(full);
    if (small == null) continue; // the native side couldn't decode it: leave it
    db.setThumbnail(t.id, small);
    done++;
    await Future<void>.delayed(pause); // keep the main thread responsive
  }
  for (final id in db.imageClipsWithoutThumbnail()) {
    final full = db.contentFor(id)?.content;
    if (full == null) continue;
    final small = await cut(full);
    if (small == null) continue;
    db.setThumbnail(id, small);
    done++;
    await Future<void>.delayed(pause);
  }
  return done;
}
