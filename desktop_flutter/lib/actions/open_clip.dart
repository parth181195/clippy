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
///
/// Images and files need the user's runtime directory: without it there is
/// no private place for the copy, and it doesn't open (no shared /tmp). A
/// symlink planted at the path is replaced, never followed; a failed write
/// returns false.
/// Only http and https open in the browser (P08-09).
bool isWebLink(String url) {
  final u = Uri.tryParse(url.trim());
  return u != null && (u.scheme == 'http' || u.scheme == 'https') && u.host.isNotEmpty;
}

Future<bool> openClip(ClippyDb db, ClipSummary c, {required String? runtimeDir, CommandRunner? run}) async {
  final r = run ?? runCommand;
  const timeout = Duration(seconds: 5);
  switch (c.type) {
    case ContentType.link:
      final content = db.contentFor(c.id);
      if (content == null) return false;
      final url = utf8.decode(content.content, allowMalformed: true).trim();
      if (!isWebLink(url)) return false;
      return await r('xdg-open', [url], timeout) == null;
    case ContentType.image || ContentType.file:
      if (runtimeDir == null) return false;
      final content = db.contentFor(c.id);
      if (content == null) return false;
      final String path;
      try {
        final dir = Directory(openDir(runtimeDir))..createSync(recursive: true);
        final chmod = await Process.run('chmod', ['700', dir.path]);
        if (chmod.exitCode != 0) return false;
        path = '${dir.path}/${c.id}.${_ext(c)}';
        final link = Link(path);
        if (link.existsSync() || FileSystemEntity.typeSync(path, followLinks: false) != FileSystemEntityType.notFound) {
          // Removes a file, or a link itself, never what a link points at.
          File(path).existsSync() && !FileSystemEntity.isLinkSync(path) ? File(path).deleteSync() : link.deleteSync();
        }
        final f = File(path)..createSync(exclusive: true);
        await f.writeAsBytes(content.content, flush: true);
      } on FileSystemException {
        return false;
      }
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
