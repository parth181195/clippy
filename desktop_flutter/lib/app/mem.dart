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
  return [for (final k in ['heap', 'dart', 'anon', 'gpu', 'libs', 'other']) '$k=${(sums[k] ?? 0) ~/ 1024}'].join(' ');
}

void logLine(String s) {
  stdout.writeln('[clippy] $s');
  LogFiles.current?.write(s);
}
