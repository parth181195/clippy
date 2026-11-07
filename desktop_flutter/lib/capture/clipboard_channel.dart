import 'dart:async';
import 'package:flutter/services.dart';

/// A clipboard owner change, reported by the native runner.
class ClipboardChange {
  const ClipboardChange({required this.targets, required this.ownedByUs});
  final List<String> targets;

  /// Clippy wrote this data itself (e.g. to paste): never capture it.
  final bool ownedByUs;
}

/// An image read: the full PNG (encoded bytes only; Dart never decodes it)
/// and a native thumbnail whose longest side is at most 320 px.
class ImageRead {
  const ImageRead({required this.png, required this.thumb, required this.width, required this.height, required this.sha256});
  final Uint8List png;

  /// The PNG's SHA-256 (lowercase hex), computed natively once (plan 6 Call 9).
  final String sha256;
  final Uint8List thumb;
  final int width;
  final int height;
}

/// The `clippy/clipboard` channel to the GTK runner (spec §5.1, §5.5).
class ClipboardChannel {
  ClipboardChannel({MethodChannel? channel}) : _channel = channel ?? const MethodChannel('clippy/clipboard') {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'onChange') return;
      final args = Map<Object?, Object?>.from(call.arguments as Map);
      _changes.add(ClipboardChange(
        targets: [for (final t in args['targets'] as List) t as String],
        ownedByUs: args['ownedByUs'] as bool,
      ));
    });
  }

  final MethodChannel _channel;
  final _changes = StreamController<ClipboardChange>.broadcast();

  Stream<ClipboardChange> get changes => _changes.stream;

  // [foreign] (capture's reads, plan 8 Call 2): answer null while Clippy owns
  // the clipboard, checked when asked and again when the data arrives. Other
  // readers (2FA's clear-if-unchanged, Ente import's paste) read Clippy's own
  // writes too.
  Future<String?> readText({bool foreign = false}) => _channel.invokeMethod<String>('readText', foreign);

  Future<ImageRead?> readImage({bool foreign = false}) async {
    final m = await _channel.invokeMapMethod<String, Object?>('readImage', foreign);
    if (m == null) return null;
    return ImageRead(
      png: m['png'] as Uint8List,
      thumb: m['thumb'] as Uint8List,
      width: m['width'] as int,
      height: m['height'] as int,
      sha256: m['sha256'] as String,
    );
  }

  Future<bool> hasTarget(String target, {bool foreign = false}) async =>
      await _channel.invokeMethod<bool>('hasTarget', [target, foreign]) ?? false;

  Future<bool> isOwnedByUs() async => await _channel.invokeMethod<bool>('isOwnedByUs') ?? false;

  Future<void> writeText(String text) => _channel.invokeMethod<void>('writeText', text);

  Future<void> writeImage(Uint8List png) => _channel.invokeMethod<void>('writeImage', png);

  /// A thumbnail (PNG, longest side at most 320) cut natively from [png], or
  /// null if it can't be decoded. The full-size decode stays native.
  Future<Uint8List?> thumbnail(Uint8List png) => _channel.invokeMethod<Uint8List>('thumbnail', png);

  /// Hands freed native heap pages back to the OS (`malloc_trim`).
  Future<void> trim() => _channel.invokeMethod<void>('trim');
}
