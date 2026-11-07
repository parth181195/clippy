import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:clippy_desktop/shot/png_info.dart';
import 'package:clippy_desktop/shot/portal_shots.dart';
import 'package:clippy_desktop/shot/shot_source.dart';
import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';

const fileUri = 'file:///home/u/Pictures/Screenshots/Screenshot%20From%202026-11-07%2010-11-12%20%C3%A9.png';

/// A fake portal: Screenshot answers with [code] (and the URI on success),
/// [early]: before the call's reply; null: never.
class FakeShotPortal extends DBusObject {
  FakeShotPortal(this.bus, {this.code, this.early = false}) : super(DBusObjectPath('/org/freedesktop/portal/desktop'));
  final DBusClient bus;
  final int? code;
  final bool early;
  Map<String, DBusValue>? options;

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.interface != 'org.freedesktop.portal.Screenshot' || call.name != 'Screenshot') {
      return DBusMethodErrorResponse.unknownMethod();
    }
    options = call.values[1].asStringVariantDict();
    final token = options!['handle_token']!.asString();
    final path = DBusObjectPath('/org/freedesktop/portal/desktop/request/x/$token');
    Future<void> respond() => bus.emitSignal(path: path, interface: 'org.freedesktop.portal.Request', name: 'Response', values: [
          DBusUint32(code!),
          DBusDict.stringVariant({if (code == 0) 'uri': const DBusString(fileUri)}),
        ]);
    if (code != null) {
      if (early) {
        await respond(); // the Response before the reply
      } else {
        unawaited(Future<void>.delayed(const Duration(milliseconds: 30), respond));
      }
    }
    return DBusMethodSuccessResponse([path]);
  }
}

void main() {
  late DBusServer server;
  late DBusClient portalSide, appSide;
  FakeShotPortal? portal;
  Future<void> start({int? code, bool early = false, bool register = true}) async {
    server = DBusServer();
    final address = await server.listenAddress(DBusAddress.unix(dir: Directory.systemTemp));
    portalSide = DBusClient(address);
    appSide = DBusClient(address);
    if (!register) return;
    await portalSide.requestName('org.freedesktop.portal.Desktop');
    await portalSide.registerObject(portal = FakeShotPortal(portalSide, code: code, early: early));
  }

  tearDown(() async {
    await appSide.close();
    await portalSide.close();
    await server.close();
  });

  test("a shot returns the uri's path, asked with interactive and modal", () async {
    await start(code: 0);
    final r = await PortalShots(appSide).capture();
    expect((r as ShotTaken).path, '/home/u/Pictures/Screenshots/Screenshot From 2026-11-07 10-11-12 é.png');
    expect((portal!.options!['interactive']!.asBoolean(), portal!.options!['modal']!.asBoolean()), (true, true));
  });

  test('code 1 is ShotCancelled; code 2, no portal and no answer in time are ShotFailed', () async {
    await start(code: 1);
    expect(await PortalShots(appSide).capture(), isA<ShotCancelled>());
    await tearDownNow(appSide, portalSide, server);
    await start(code: 2);
    expect(await PortalShots(appSide).capture(), isA<ShotFailed>());
    await tearDownNow(appSide, portalSide, server);
    await start(register: false);
    expect(((await PortalShots(appSide).capture()) as ShotFailed).reason, 'Screenshots need the desktop portal');
    await tearDownNow(appSide, portalSide, server);
    await start();
    expect(await PortalShots(appSide, timeout: const Duration(milliseconds: 100)).capture(), isA<ShotFailed>());
  });

  test("a Response that beats the call's reply is still matched", () async {
    await start(code: 0, early: true);
    expect(await PortalShots(appSide).capture(), isA<ShotTaken>());
  });

  test('pngSize reads 2560x1440 from the header and refuses a JPEG', () {
    final png = Uint8List(24)
      ..setAll(0, [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 13])
      ..setAll(12, 'IHDR'.codeUnits);
    ByteData.sublistView(png)
      ..setUint32(16, 2560)
      ..setUint32(20, 1440);
    expect(pngSize(png), (2560, 1440));
    expect(pngSize(Uint8List.fromList([0xff, 0xd8, 0xff, ...List.filled(30, 0)])), isNull);
  });
}

Future<void> tearDownNow(DBusClient a, DBusClient b, DBusServer s) async {
  await a.close();
  await b.close();
  await s.close();
}
