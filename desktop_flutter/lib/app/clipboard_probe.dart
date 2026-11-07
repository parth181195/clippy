import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../capture/clipboard_channel.dart';
import 'mem.dart' show mallocMmapMb;

/// `--clipboard-probe` (test only): prints each clipboard change and what the
/// native channel reads, for tool/it/clipboard.sh to assert on.
Future<void> runClipboardProbe(ClipboardChannel ch) async {
  ch.changes.listen((c) async {
    stdout.writeln('[probe] change targets=${c.targets.join(',')} owned=${c.ownedByUs}');
    if (c.ownedByUs) return;
    if (c.targets.any((t) => t.startsWith('image/'))) {
      final reading = ch.readImage();
      // The main thread stays free while the image decodes on a worker:
      // a text read answers at once (plan 6 Call 9).
      final t0 = DateTime.now();
      await ch.readText();
      stdout.writeln('[probe] text during image: ${DateTime.now().difference(t0).inMilliseconds} ms');
      final image = await reading;
      if (image == null) return;
      final (tw, th) = _pngSize(image.thumb);
      stdout.writeln('[probe] image ${image.width}x${image.height} thumb=${tw}x$th');
    } else {
      stdout.writeln('[probe] text=${await ch.readText()}');
    }
  });
  await ch.writeText('self');
  // The native heap once a second, for clipboard.sh to take medians of: the
  // app's own start-up grows it by 15 MB in the first 10 s, and samples swing
  // by about 5 MB, so one sample at start against one after the images
  // measured start-up, not the decode (plan 8 Task 6). What the decode leaves
  // resident is the settled median after the images less the one before
  // (spec §5.5 rule 4: free deterministically, then trim): `[heap]` for small
  // allocations, malloc's mmapped blocks for the large buffers.
  Timer.periodic(
      const Duration(seconds: 1), (_) => stdout.writeln('[probe] heap=${_heapMb()} MB mmap=${mallocMmapMb()} MB'));
}

/// Resident size of the C heap mapping (`[heap]`), in MB. Dart's own heap
/// lives in separate mappings, so this is the native side alone.
int _heapMb() {
  var inHeap = false, kb = 0;
  for (final line in File('/proc/self/smaps').readAsLinesSync()) {
    if (RegExp(r'^[0-9a-f]+-[0-9a-f]+ ').hasMatch(line)) {
      inHeap = line.endsWith('[heap]');
    } else if (inHeap && line.startsWith('Rss:')) {
      kb += int.parse(line.split(RegExp(r'\s+'))[1]);
    }
  }
  return kb ~/ 1024;
}

/// Width and height from a PNG's IHDR chunk, without decoding it.
(int, int) _pngSize(Uint8List png) {
  final d = ByteData.sublistView(png);
  return (d.getUint32(16), d.getUint32(20));
}
