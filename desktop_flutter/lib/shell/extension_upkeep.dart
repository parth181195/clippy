import 'dart:async';
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:path/path.dart' as p;

import '../app/mem.dart' show logLine;
import 'copy_feedback.dart' show Notify;

const extensionUuid = 'clippy@io.clippy';

enum ExtensionSync { installed, updated, current }

final _notShipped = RegExp(r'(?:^|/)(Makefile|README\.md|clippy\.zip|\.git|test)(?:$|/)');

/// The files the extension ships, relative to [dir].
List<String> shippedFiles(String dir) => [
      for (final e in Directory(dir).listSync(recursive: true, followLinks: false))
        if (e is File && !_notShipped.hasMatch(p.relative(e.path, from: dir))) p.relative(e.path, from: dir),
    ]..sort();

/// Copies the bundled extension to [dest] unless every shipped file there
/// already matches byte for byte: contents, not version-name (P13-10).
ExtensionSync syncExtensionFiles(String src, String dest) {
  final had = File(p.join(dest, 'metadata.json')).existsSync();
  final files = shippedFiles(src);
  bool same(String rel) {
    try {
      final a = File(p.join(src, rel)).readAsBytesSync(), b = File(p.join(dest, rel)).readAsBytesSync();
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (a[i] != b[i]) return false;
      }
      return true;
    } on FileSystemException {
      return false;
    }
  }

  if (had && files.every(same)) return ExtensionSync.current;
  // The whole extension into a sibling folder, then swapped in: a copy that
  // fails part-way leaves the old one whole (plan 7 final review).
  final next = Directory('$dest.next'), old = Directory('$dest.old');
  for (final d in [next, old]) {
    if (d.existsSync()) d.deleteSync(recursive: true);
  }
  try {
    for (final rel in files) {
      final to = File(p.join(next.path, rel));
      to.parent.createSync(recursive: true);
      to.writeAsBytesSync(File(p.join(src, rel)).readAsBytesSync(), flush: true);
    }
  } on FileSystemException {
    if (next.existsSync()) next.deleteSync(recursive: true);
    rethrow;
  }
  final current = Directory(dest);
  if (current.existsSync()) current.renameSync(old.path);
  next.renameSync(dest);
  if (old.existsSync()) old.deleteSync(recursive: true);
  return had ? ExtensionSync.updated : ExtensionSync.installed;
}

/// The extension in this build's bundle (`data/gnome-extension`), or
/// CLIPPY_EXTENSION_DIR (test only).
String? bundledExtensionDir(Map<String, String> env, {String? executable}) {
  final dirs = [
    ?env['CLIPPY_EXTENSION_DIR'],
    p.join(p.dirname(executable ?? Platform.resolvedExecutable), 'data', 'gnome-extension'),
  ];
  return dirs.where((d) => File(p.join(d, 'metadata.json')).existsSync()).firstOrNull;
}

/// GNOME only (PN-08): the bundled extension installed or updated in the
/// user's extensions folder, then enabled live over the Shell's D-Bus, as
/// Extension Manager does. An update asks for a re-login (the Shell keeps
/// running the old code); enabling that fails asks the person to.
Future<void> ensureGnomeExtension({
  required Map<String, String> env,
  required DBusClient bus,
  required Notify notify,
  String? bundled,
  Duration poll = const Duration(milliseconds: 500),
}) async {
  if (!(env['XDG_CURRENT_DESKTOP'] ?? '').toUpperCase().contains('GNOME')) return;
  final src = bundled ?? bundledExtensionDir(env);
  if (src == null) return logLine('[gnome-ext] no bundled extension');
  final data = env['XDG_DATA_HOME'] ?? p.join(env['HOME'] ?? '/', '.local', 'share');
  final dest = p.join(data, 'gnome-shell', 'extensions', extensionUuid);
  try {
    // A symlinked install (`make -C extension install`: a checkout) is the
    // person's own: enabled, never written over (plan 7 final review).
    final linked = FileSystemEntity.isLinkSync(dest);
    final r = linked ? ExtensionSync.current : syncExtensionFiles(src, dest);
    if (linked) logLine('[gnome-ext] a linked install: left as it is');
    if (r != ExtensionSync.current) logLine('[gnome-ext] ${r.name} from $src');
    if (r == ExtensionSync.updated) {
      unawaited(notify('Log out and back in to finish updating Clippy',
          'Clippy’s GNOME extension was updated; GNOME loads the new version at your next login.'));
    }
  } on FileSystemException catch (e) {
    return logLine('[gnome-ext] copy failed: ${e.osError?.message ?? e.message}');
  }
  final shell = DBusRemoteObject(bus, name: 'org.gnome.Shell', path: DBusObjectPath('/org/gnome/Shell'));
  Future<double?> state() async {
    try {
      final r = await shell.callMethod('org.gnome.Shell.Extensions', 'GetExtensionInfo', [const DBusString(extensionUuid)],
          replySignature: DBusSignature('a{sv}'));
      final info = r.values.first.asStringVariantDict();
      final s = info['state'];
      return s is DBusDouble ? s.value : (s is DBusUint32 ? s.value.toDouble() : (s is DBusInt32 ? s.value.toDouble() : null));
    } catch (_) {
      return null;
    }
  }

  // The Shell's file monitor needs a moment to see a fresh folder; then one
  // try to enable it, as v0.4.2 (an extension GNOME rejects isn't retried).
  for (var i = 0; i < 10; i++) {
    final st = await state();
    if (st == 1) return; // ENABLED
    if (st != null) {
      try {
        await shell.callMethod('org.gnome.Shell.Extensions', 'EnableExtension', [const DBusString(extensionUuid)],
            replySignature: DBusSignature('b'));
      } catch (_) {}
      if (await state() == 1) {
        logLine('[gnome-ext] enabled');
        return;
      }
      break;
    }
    await Future<void>.delayed(poll);
  }
  logLine('[gnome-ext] not enabled');
  unawaited(notify('Enable the Clippy GNOME extension',
      'Open Extension Manager and turn on “Clippy” for the top-bar icon and app-aware capture — no logout needed.'));
}
