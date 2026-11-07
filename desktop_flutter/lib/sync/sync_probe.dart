import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../app/mem.dart' show logLine;
import 'sync_service.dart';

/// `--sync-probe <dir>` (test only; tool/it/sync.sh): the commands appended
/// to `<dir>/cmd`, one a line, as tool/it/electron_host.cjs takes them for
/// v0.4.2: `pair` (writes qr.json), `send <clipId> [deviceId]`,
/// `unpair <deviceId>`, `retry`, `theme`. Results are logged as `[sync] …`,
/// never the QR or a key.
Future<void> runSyncProbe(String dir, SyncService sync) async {
  final cmd = File(p.join(dir, 'cmd'));
  if (!cmd.existsSync()) cmd.writeAsStringSync('');
  var offset = 0;
  var busy = false;
  Timer.periodic(const Duration(milliseconds: 100), (_) async {
    if (busy) return;
    busy = true;
    try {
      final all = cmd.readAsStringSync();
      if (all.length <= offset) return;
      final lines = all.substring(offset).split('\n');
      final complete = lines.sublist(0, lines.length - 1); // the last is '' or still being written
      for (final line in complete) {
        offset += line.length + 1;
        await _run(line.trim(), dir, sync);
      }
    } finally {
      busy = false;
    }
  });
  logLine('[sync] probe ready');
}

Future<void> _run(String line, String dir, SyncService sync) async {
  if (line.isEmpty) return;
  final parts = line.split(' ');
  switch (parts.first) {
    case 'pair':
      await sync.beginPairing();
      final s = sync.pairing.value;
      if (s is Waiting) {
        File(p.join(dir, 'qr.json')).writeAsStringSync(s.qrJson);
        logLine('[sync] pair waiting');
      } else {
        logLine('[sync] pair failed: ${s is Failed ? s.reason : s.runtimeType}');
      }
    case 'send':
      final r = await sync.send(int.parse(parts[1]), deviceId: parts.length > 2 ? parts[2] : null);
      logLine('[sync] send ${parts[1]} ${r.runtimeType}');
    case 'unpair':
      await sync.unpair(parts[1]);
      logLine('[sync] unpaired ${parts[1]}');
    case 'retry':
      logLine('[sync] retry ${jsonEncode(await sync.retry())}');
    case 'theme':
      sync.pushTheme();
      logLine('[sync] theme sent');
  }
}
