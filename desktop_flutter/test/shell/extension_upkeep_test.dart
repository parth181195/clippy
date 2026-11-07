import 'dart:io';

import 'package:clippy_desktop/shell/extension_upkeep.dart';
import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';

/// org.gnome.Shell.Extensions, enough to enable one extension.
class _Shell extends DBusObject {
  _Shell({this.enables = true}) : super(DBusObjectPath('/org/gnome/Shell'));
  final bool enables;
  double state = 2; // DISABLED, once the Shell has seen the folder
  final calls = <String>[];
  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    calls.add(call.name);
    switch (call.name) {
      case 'GetExtensionInfo':
        return DBusMethodSuccessResponse([DBusDict.stringVariant({'state': DBusDouble(state)})]);
      case 'EnableExtension':
        if (enables) state = 1;
        return DBusMethodSuccessResponse([DBusBoolean(enables)]);
    }
    return DBusMethodErrorResponse.unknownMethod();
  }
}

void main() {
  late Directory tmp;
  late String src, data, dest;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-ext-');
    src = '${tmp.path}/bundle';
    data = '${tmp.path}/data';
    dest = '$data/gnome-shell/extensions/clippy@io.clippy';
    for (final (f, body) in [
      ('metadata.json', '{"version-name": "0.5.0"}'),
      ('extension.js', 'new'),
      ('introspect.js', 'x'),
      ('icons/clippy-symbolic.png', 'png'),
      ('Makefile', 'no'),
      ('README.md', 'no'),
      ('test/introspect.test.js', 'no'),
    ]) {
      File('$src/$f')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(body);
    }
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('missing: installed; the same: nothing written; one file changed: updated; never the dev files (P13-10)', () {
    expect(shippedFiles(src), ['extension.js', 'icons/clippy-symbolic.png', 'introspect.js', 'metadata.json']);
    expect(syncExtensionFiles(src, dest), ExtensionSync.installed);
    expect(File('$dest/Makefile').existsSync() || Directory('$dest/test').existsSync(), false);
    final before = File('$dest/extension.js').lastModifiedSync();
    expect(syncExtensionFiles(src, dest), ExtensionSync.current);
    expect(File('$dest/extension.js').lastModifiedSync(), before);
    File('$dest/extension.js').writeAsStringSync('old 0.4.2');
    expect(syncExtensionFiles(src, dest), ExtensionSync.updated);
    expect(File('$dest/extension.js').readAsStringSync(), 'new');
    expect(Directory(dest).listSync(recursive: true).where((e) => e.path.endsWith('.part')), isEmpty);
  });

  group('ensureGnomeExtension', () {
    late DBusServer server;
    late DBusClient shellSide, appSide;
    final notes = <String>[];
    Future<_Shell> shell({bool enables = true}) async {
      final s = _Shell(enables: enables);
      await shellSide.requestName('org.gnome.Shell');
      await shellSide.registerObject(s);
      return s;
    }

    setUp(() async {
      notes.clear();
      server = DBusServer();
      final address = await server.listenAddress(DBusAddress.unix(dir: Directory.systemTemp));
      shellSide = DBusClient(address);
      appSide = DBusClient(address);
    });
    tearDown(() async {
      await appSide.close();
      await shellSide.close();
      await server.close();
    });
    Future<void> run(Map<String, String> env) => ensureGnomeExtension(
        env: {'XDG_DATA_HOME': data, ...env},
        bus: appSide,
        notify: (t, b) async => notes.add(t),
        bundled: src,
        poll: const Duration(milliseconds: 10));

    test('not GNOME: nothing at all', () async {
      final s = await shell();
      await run({'XDG_CURRENT_DESKTOP': 'KDE'});
      expect(Directory(dest).existsSync(), false);
      expect(s.calls, isEmpty);
    });

    test('first run: installed and enabled live, no notice; an update asks for a re-login', () async {
      final s = await shell();
      await run({'XDG_CURRENT_DESKTOP': 'ubuntu:GNOME'});
      expect(s.calls, containsAllInOrder(['GetExtensionInfo', 'EnableExtension']));
      expect(s.state, 1.0);
      expect(notes, isEmpty);
      File('$dest/extension.js').writeAsStringSync('old 0.4.2');
      await run({'XDG_CURRENT_DESKTOP': 'GNOME'});
      expect(notes, ['Log out and back in to finish updating Clippy']);
    });

    test("enabling that doesn't take asks the person to, after one try as v0.4.2", () async {
      final s = await shell(enables: false);
      await run({'XDG_CURRENT_DESKTOP': 'GNOME'});
      expect(notes, ['Enable the Clippy GNOME extension']);
      expect(s.calls.where((c) => c == 'EnableExtension'), hasLength(1));
    });
  });

  test('a symlinked install is left as it is; a failed copy leaves the old one whole (plan 7 final review)', () async {
    final checkout = Directory('${tmp.path}/checkout')..createSync();
    File('${checkout.path}/extension.js').writeAsStringSync('dev');
    Directory(dest).parent.createSync(recursive: true);
    Link(dest).createSync(checkout.path);
    final server = DBusServer();
    final address = await server.listenAddress(DBusAddress.unix(dir: Directory.systemTemp));
    final app = DBusClient(address);
    await ensureGnomeExtension(
        env: {'XDG_DATA_HOME': data, 'XDG_CURRENT_DESKTOP': 'GNOME'}, bus: app, notify: (_, _) async {}, bundled: src, poll: Duration.zero);
    await app.close();
    await server.close();
    expect(File('${checkout.path}/extension.js').readAsStringSync(), 'dev');
    Link(dest).deleteSync();
    expect(syncExtensionFiles(src, dest), ExtensionSync.installed);
    File('$dest/extension.js').writeAsStringSync('old');
    Process.runSync('chmod', ['000', '$src/introspect.js']);
    addTearDown(() => Process.runSync('chmod', ['644', '$src/introspect.js']));
    expect(() => syncExtensionFiles(src, dest), throwsA(isA<FileSystemException>()));
    expect(File('$dest/extension.js').readAsStringSync(), 'old');
    expect(Directory('$dest.next').existsSync(), false);
  });
}
