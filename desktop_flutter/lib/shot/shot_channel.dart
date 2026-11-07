import 'package:flutter/services.dart';

import 'stroke.dart';

/// The shot at the size it's shown; [width] and [height] are the source's.
class ShotPreview {
  const ShotPreview(this.png, this.width, this.height, {this.thumb});
  final Uint8List png;
  final int width, height;

  /// The shot's ≤ 320 px thumbnail, from the same decode.
  final Uint8List? thumb;
}

/// The final render: the full-size PNG, a ≤ 320 px thumbnail, its hash.
class ShotRender {
  const ShotRender({required this.png, required this.thumb, required this.width, required this.height, required this.sha256});
  final Uint8List png, thumb;
  final int width, height;
  final String sha256;
}

/// A shot the editor can't take.
class ShotError implements Exception {
  const ShotError(this.message);
  final String message;
}

/// `clippy/shot` (plan 6 Call 4): the preview and the render, natively, on
/// a worker; Dart only holds PNG bytes (spec §5.5 rules 1 and 4).
class ShotChannel {
  ShotChannel({MethodChannel? channel}) : _channel = channel ?? const MethodChannel('clippy/shot');
  final MethodChannel _channel;

  static ShotError _error(PlatformException e) => ShotError(
      e.code == 'too-large' ? 'This screenshot is too large to edit' : 'Couldn’t open the screenshot');

  Future<ShotPreview> preview(Uint8List png, {required int maxWidth, required int maxHeight}) async {
    try {
      final m = await _channel.invokeMapMethod<String, Object?>('preview', {'png': png, 'maxWidth': maxWidth, 'maxHeight': maxHeight});
      return ShotPreview(m!['png']! as Uint8List, m['width']! as int, m['height']! as int, thumb: m['thumb'] as Uint8List?);
    } on PlatformException catch (e) {
      throw _error(e);
    }
  }

  Future<ShotRender> render(Uint8List png, List<ShotStroke> strokes) async {
    try {
      final m = await _channel.invokeMapMethod<String, Object?>(
          'render', {'png': png, 'strokes': [for (final s in strokes) s.toWire()]});
      return ShotRender(
          png: m!['png']! as Uint8List,
          thumb: m['thumb']! as Uint8List,
          width: m['width']! as int,
          height: m['height']! as int,
          sha256: m['sha256']! as String);
    } on PlatformException catch (e) {
      throw _error(e);
    }
  }
}
