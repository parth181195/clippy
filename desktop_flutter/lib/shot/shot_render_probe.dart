import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Color;

import 'package:path/path.dart' as p;

import 'shot_channel.dart';
import 'stroke.dart';

/// `--shot-render <dir>` (test only; tool/it/shot-render.sh): renders each
/// job in `<dir>/jobs.json` through the native channel, with no window, and
/// writes what came back for the script's pixel checks.
Future<void> runShotRender(String dir) async {
  final ch = ShotChannel();
  final jobs = (jsonDecode(File(p.join(dir, 'jobs.json')).readAsStringSync()) as List).cast<Map<String, Object?>>();
  final results = <Map<String, Object?>>[];
  for (final j in jobs) {
    final png = File(p.join(dir, j['in']! as String)).readAsBytesSync();
    final name = j['out']! as String;
    try {
      if (j['preview'] case [final int w, final int h]) {
        final r = await ch.preview(png, maxWidth: w, maxHeight: h);
        File(p.join(dir, name)).writeAsBytesSync(r.png);
        results.add({'out': name, 'width': r.width, 'height': r.height});
      } else {
        final strokes = [
          for (final s in (j['strokes'] as List? ?? const []).cast<Map<String, Object?>>())
            ShotStroke(
                tool: ShotTool.values[s['tool']! as int],
                colour: Color(s['argb']! as int),
                width: (s['width']! as num).toDouble(),
                points: Float32List.fromList([for (final v in s['points']! as List) (v as num).toDouble()])),
        ];
        final r = await ch.render(png, strokes);
        File(p.join(dir, name)).writeAsBytesSync(r.png);
        File(p.join(dir, '$name.thumb.png')).writeAsBytesSync(r.thumb);
        results.add({'out': name, 'width': r.width, 'height': r.height, 'sha256': r.sha256});
      }
    } on ShotError catch (e) {
      results.add({'out': name, 'error': e.message});
    }
  }
  File(p.join(dir, 'results.json')).writeAsStringSync(jsonEncode(results));
  stdout.writeln('[shot] rendered ${results.length}');
}
