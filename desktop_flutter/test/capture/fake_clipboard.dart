import 'dart:async';
import 'dart:typed_data';

import 'package:clippy_desktop/capture/clipboard_channel.dart';

/// A scriptable clipboard: set [text], [targets], [image] and [owned], then
/// [emitChange]. Counts reads so tests can assert what was (not) read. A
/// foreign read answers nothing while [owned], as the native side does; set
/// [hangText] or [hangImage] to make reads wait for a stuck owner.
class FakeClipboard implements ClipboardChannel {
  String? text;
  List<String> targets = const ['UTF8_STRING'];
  ImageRead? image;
  bool owned = false;
  int textReads = 0, imageReads = 0;
  Completer<String?>? hangText;
  Completer<ImageRead?>? hangImage;
  final _changes = StreamController<ClipboardChange>.broadcast();

  void emitChange() => _changes.add(ClipboardChange(targets: targets, ownedByUs: owned));

  @override
  Stream<ClipboardChange> get changes => _changes.stream;
  @override
  Future<String?> readText({bool foreign = false}) async {
    textReads++;
    if (hangText case final h?) return h.future;
    return foreign && owned ? null : text;
  }

  /// How long an image read takes (a large shot's decode).
  Duration imageDelay = Duration.zero;

  @override
  Future<ImageRead?> readImage({bool foreign = false}) async {
    imageReads++;
    if (hangImage case final h?) return h.future;
    if (imageDelay > Duration.zero) await Future<void>.delayed(imageDelay);
    return foreign && owned ? null : image;
  }

  @override
  Future<bool> hasTarget(String target, {bool foreign = false}) async => !(foreign && owned) && targets.contains(target);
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
