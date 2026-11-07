import 'dart:typed_data';
import 'dart:convert';
import 'dart:io';

import '../data/clip.dart';
import '../data/clippy_db.dart';
import 'detect.dart';
import 'watcher.dart';

/// A text clip's stored preview: its first 280 UTF-16 units, like v0.4.2's
/// `slice(0, 280)`. Search sees only this (P02-02).
String previewFor(String text) => text.length > 280 ? text.substring(0, 280) : text;

/// Stores what the watcher captures (v0.4.2 `pipeline.ts`): skips excluded
/// apps, types text, keeps the full content with a 280-character preview,
/// stores images with their native thumbnail, and prunes after each new clip.
class CapturePipeline {
  CapturePipeline({
    required this.db,
    required this.excludedApps,
    required this.historySize,
    required this.focusedApp,
    required this.onNewClip,
    int Function()? nowMs,
  }) : _now = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  final ClippyDb db;
  final List<String> Function() excludedApps;
  final int Function() historySize;
  final String? Function() focusedApp;
  final void Function(int id, ContentType type) onNewClip;
  final int Function() _now;

  void handle(CapturedClip clip) {
    final focused = focusedApp();
    if (focused != null && excludedApps().any((a) => a.toLowerCase() == focused.toLowerCase())) return;
    try {
      switch (clip) {
        case CapturedText(:final text, :final mime):
          final type = detectText(text, focused);
          final r = db.insertClip(
            type: type,
            content: utf8.encode(text),
            mime: mime,
            preview: previewFor(text),
            sourceApp: focused,
            nowMs: _now(),
          );
          if (r.wasNew) _added(r.id, type);
        case CapturedImage(:final image):
          final r = db.insertClip(
            type: ContentType.image,
            content: image.png,
            mime: 'image/png',
            preview: 'Image ${image.width}×${image.height}',
            sourceApp: focused,
            nowMs: _now(),
            contentHash: image.sha256, // hashed once, natively
          );
          if (r.wasNew) {
            db.setThumbnail(r.id, image.thumb);
            _added(r.id, ContentType.image);
          }
      }
    } catch (e) {
      // A failed insert skips this copy; capture keeps running (P01-20).
      stderr.writeln('[clippy] capture insert failed: $e');
    }
  }

  /// An image Clippy made itself (a screenshot, plan 6 Call 2): stored,
  /// thumbnailed, announced and pruned like a capture, whatever app has
  /// focus. Null when it was already in history.
  int? storeOwnImage(
      {required Uint8List png,
      required Uint8List thumb,
      required int width,
      required int height,
      String? sha256,
      required String sourceApp}) {
    final r = db.insertClip(
        type: ContentType.image,
        content: png,
        mime: 'image/png',
        preview: 'Image $width×$height',
        sourceApp: sourceApp,
        nowMs: _now(),
        contentHash: sha256);
    if (!r.wasNew) return null;
    db.setThumbnail(r.id, thumb);
    _added(r.id, ContentType.image);
    return r.id;
  }

  void _added(int id, ContentType type) {
    onNewClip(id, type);
    db.prune(historySize());
  }
}
