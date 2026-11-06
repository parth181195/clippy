import 'dart:io';

/// PSS and USS (private pages) of this process, in MB: "pss=… uss=…".
String memNow() {
  final s = File('/proc/self/smaps_rollup').readAsStringSync();
  int kb(String key) => int.parse(RegExp('^$key:\\s+(\\d+) kB', multiLine: true).firstMatch(s)!.group(1)!);
  final pss = kb('Pss') ~/ 1024;
  final uss = (kb('Private_Clean') + kb('Private_Dirty')) ~/ 1024;
  return 'pss=$pss uss=$uss';
}

void logLine(String s) => stdout.writeln('[clippy] $s');
