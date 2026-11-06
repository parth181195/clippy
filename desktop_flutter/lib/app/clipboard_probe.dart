import 'dart:io';
import 'dart:typed_data';

import '../capture/clipboard_channel.dart';

/// `--clipboard-probe` (test only): prints each clipboard change and what the
/// native channel reads, for tool/it/clipboard.sh to assert on.
Future<void> runClipboardProbe(ClipboardChannel ch) async {
  ch.changes.listen((c) async {
    stdout.writeln('[probe] change targets=${c.targets.join(',')} owned=${c.ownedByUs}');
    if (c.ownedByUs) return;
    if (c.targets.any((t) => t.startsWith('image/'))) {
      final image = await ch.readImage();
      if (image == null) return;
      final (tw, th) = _pngSize(image.thumb);
      stdout.writeln('[probe] image ${image.width}x${image.height} thumb=${tw}x$th');
    } else {
      stdout.writeln('[probe] text=${await ch.readText()}');
    }
  });
  await ch.writeText('self');
}

/// Width and height from a PNG's IHDR chunk, without decoding it.
(int, int) _pngSize(Uint8List png) {
  final d = ByteData.sublistView(png);
  return (d.getUint32(16), d.getUint32(20));
}
