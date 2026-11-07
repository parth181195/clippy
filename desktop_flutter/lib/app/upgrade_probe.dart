import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../codes/codes_service.dart';
import '../codes/otp.dart';
import '../data/clippy_db.dart';
import 'mem.dart' show logLine;

/// `--upgrade-probe <dir>` (test only; tool/it/upgrade.sh): what 0.5 makes of
/// a v0.4.2 profile, written to `<dir>/flutter.json` (throwaway test secrets,
/// never a real profile's): the counts, each code's current value, the paired
/// phones. Then it adds a code from `<dir>/add.json` for v0.4.2 to read back,
/// and says `[probe] done`.
Future<void> runUpgradeProbe(String dir, {required ClippyDb db, required CodesService codes}) async {
  final n = db.clipCounts();
  final at = DateTime.now().millisecondsSinceEpoch;
  final rows = {for (final r in db.otpRows()) r['id'] as int: r};
  final out = {
    'keyring': codes.storage.available ? codes.storage.backend : 'none',
    'clips': n.clips,
    'favourites': n.favourites,
    'pinned': n.pinned,
    'images': n.images,
    'at': at,
    'codes': [
      for (final c in codes.now(at)) {'issuer': rows[c.id]?['issuer'], 'code': c.code, 'broken': c.broken},
    ],
    'paired': [for (final d in db.pairedDevices()) d.deviceId],
  };
  File(p.join(dir, 'flutter.json')).writeAsStringSync(jsonEncode(out));
  final add = jsonDecode(File(p.join(dir, 'add.json')).readAsStringSync()) as Map<String, Object?>;
  final r = codes.add(CodeInput(
      issuer: add['issuer']! as String,
      account: add['account']! as String,
      secret: add['secret']! as String,
      kind: OtpKind.totp,
      algorithm: OtpAlgorithm.sha1,
      digits: 6,
      period: 30));
  logLine('[probe] added a code: ${r.error ?? 'ok'}');
  logLine('[probe] done');
}
