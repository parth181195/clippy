import 'dart:convert';
import 'dart:io';

import '../data/clip.dart';
import '../data/clippy_db.dart';
import 'run_action.dart';

/// Where Ctrl+O puts an image or file so its app can open it: the user-only
/// runtime directory, emptied at every start (plan 2a Call 15).
String openDir(String runtimeDir) => '$runtimeDir/clippy/open';

void emptyOpenDir(String runtimeDir) {
  final d = Directory(openDir(runtimeDir));
  if (!d.existsSync()) return;
  for (final e in d.listSync()) {
    e.deleteSync(recursive: true);
  }
}

/// Ctrl+O (Call 15): a link opens its URL; an image or file opens in its app
/// from a copy in the runtime directory. Anything else does nothing.
Future<bool> openClip(ClippyDb db, ClipSummary c, {required String runtimeDir, CommandRunner? run}) async {
  final r = run ?? runCommand;
  const timeout = Duration(seconds: 5);
  switch (c.type) {
    case ContentType.link:
      final content = db.contentFor(c.id);
      if (content == null) return false;
      return await r('xdg-open', [utf8.decode(content.content, allowMalformed: true).trim()], timeout) == null;
    case ContentType.image || ContentType.file:
      final content = db.contentFor(c.id);
      if (content == null) return false;
      final dir = Directory(openDir(runtimeDir))..createSync(recursive: true);
      await Process.run('chmod', ['700', dir.path]);
      final path = '${dir.path}/${c.id}.${_ext(c)}';
      File(path).writeAsBytesSync(content.content, flush: true);
      return await r('xdg-open', [path], timeout) == null;
    default:
      return false;
  }
}

String _ext(ClipSummary c) {
  if (c.type == ContentType.image) return 'png';
  final m = RegExp(r'\.([A-Za-z0-9]{1,8})$').firstMatch(c.preview);
  if (m != null) return m[1]!.toLowerCase();
  return switch (c.mime) {
    'application/pdf' => 'pdf',
    'image/jpeg' => 'jpg',
    'image/png' => 'png',
    'application/zip' => 'zip',
    _ => 'bin',
  };
}
