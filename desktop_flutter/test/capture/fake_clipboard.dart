import 'dart:async';
import 'dart:typed_data';

import 'package:clippy_desktop/capture/clipboard_channel.dart';

/// A scriptable clipboard: set [text], [targets], [image] and [owned], then
/// [emitChange]. Counts reads so tests can assert what was (not) read.
class FakeClipboard implements ClipboardChannel {
  String? text;
  List<String> targets = const ['UTF8_STRING'];
  ImageRead? image;
  bool owned = false;
  int textReads = 0, imageReads = 0;
  final _changes = StreamController<ClipboardChange>.broadcast();

  void emitChange() => _changes.add(ClipboardChange(targets: targets, ownedByUs: owned));

  @override
  Stream<ClipboardChange> get changes => _changes.stream;
  @override
  Future<String?> readText() async {
    textReads++;
    return text;
  }

  /// How long an image read takes (a large shot's decode).
  Duration imageDelay = Duration.zero;

  @override
  Future<ImageRead?> readImage() async {
    imageReads++;
    if (imageDelay > Duration.zero) await Future<void>.delayed(imageDelay);
    return image;
  }

  @override
  Future<bool> hasTarget(String target) async => targets.contains(target);
  @override
  Future<bool> isOwnedByUs() async => owned;
  @override
  Future<void> writeText(String text) async {}
  @override
  Future<void> writeImage(Uint8List png) async {}
  @override
  Future<Uint8List?> thumbnail(Uint8List png) async => null;
  @override
  Future<void> trim() async {}
}
