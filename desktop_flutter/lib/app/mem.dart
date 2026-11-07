import 'dart:ffi';
import 'dart:io';

import 'log_files.dart';

/// PSS and USS (private pages) of this process, in MB: "pss=… uss=…".
String memNow() {
  final s = File('/proc/self/smaps_rollup').readAsStringSync();
  int kb(String key) => int.parse(RegExp('^$key:\\s+(\\d+) kB', multiLine: true).firstMatch(s)!.group(1)!);
  final pss = kb('Pss') ~/ 1024;
  final uss = (kb('Private_Clean') + kb('Private_Dirty')) ~/ 1024;
  return 'pss=$pss uss=$uss';
}

/// PSS by kind of mapping, in MB, for diagnosis: the native heap, anonymous
/// memory (the Dart heap and large mallocs), GPU / DRM buffers, libraries.
String memBreakdown() {
  final sums = <String, int>{};
  String kind = 'other';
  for (final line in File('/proc/self/smaps').readAsLinesSync()) {
    final m = RegExp(r'^[0-9a-f]+-[0-9a-f]+ \S+ \S+ \S+ \S+\s*(.*)$').firstMatch(line);
    if (m != null) {
      final name = m[1]!;
      kind = name == '[heap]'
          ? 'heap'
          : name.contains('dart')
              ? 'dart'
              : name.isEmpty || name.startsWith('[anon')
              ? 'anon'
              : name.contains('/dev/dri') || name.contains('drm') || name.startsWith('/memfd:') || name.contains('nvidia')
                  ? 'gpu'
                  : name.endsWith('.so') || name.contains('.so.')
                      ? 'libs'
                      : 'other';
      continue;
    }
    if (line.startsWith('Pss:')) sums[kind] = (sums[kind] ?? 0) + int.parse(RegExp(r'(\d+)').firstMatch(line)![1]!);
  }
  return [
    for (final k in ['heap', 'dart', 'anon', 'gpu', 'libs', 'other']) '$k=${(sums[k] ?? 0) ~/ 1024}',
    _mallocStats(),
  ].join(' ');
}

/// glibc's own count over all arenas, in MB: bytes in use, free bytes held in
/// the arenas, and mmapped blocks. In use growing is a leak; free growing is
/// fragmentation.
/// The mmapped blocks malloc holds, in MB: since the 128 KB threshold
/// (d527155) every large buffer lives here, so the clipboard probe watches it
/// for a decode that isn't freed (plan 8 Task 6). -1 if glibc can't say.
int mallocMmapMb() {
  try {
    return _mallinfo2().hblkhd >> 20;
  } catch (_) {
    return -1;
  }
}

String _mallocStats() {
  try {
    final m = _mallinfo2();
    return 'malloc=${m.uordblks >> 20}/free=${m.fordblks >> 20}/mmap=${m.hblkhd >> 20}';
  } catch (_) {
    return 'malloc=?';
  }
}

final class _MallInfo2 extends Struct {
  @Size()
  external int arena, ordblks, smblks, hblks, hblkhd, usmblks, fsmblks, uordblks, fordblks, keepcost;
}

final _mallinfo2 = DynamicLibrary.process().lookupFunction<_MallInfo2 Function(), _MallInfo2 Function()>('mallinfo2');

void logLine(String s) {
  stdout.writeln('[clippy] $s');
  LogFiles.current?.write(s);
}
