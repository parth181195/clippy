import 'dart:io';

import 'package:clippy_desktop/shell/colour_picker.dart';
import 'package:dbus/dbus.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

/// A fake XDG portal: PickColor hands back a request path, then (after a
/// moment) emits that request's Response — or never does.
class FakePortal extends DBusObject {
  FakePortal(this.bus, {this.response, this.colour}) : super(DBusObjectPath('/org/freedesktop/portal/desktop'));
  final DBusClient bus;
  final int? response;
  final (double, double, double)? colour;

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.interface != 'org.freedesktop.portal.Screenshot' || call.name != 'PickColor') {
      return DBusMethodErrorResponse.unknownMethod();
    }
    final token = (call.values[1] as DBusDict).children[const DBusString('handle_token')]?.asVariant().asString() ?? 't';
    final path = DBusObjectPath('/org/freedesktop/portal/desktop/request/x/$token');
    final r = response;
    if (r != null) {
      Future.delayed(const Duration(milliseconds: 30), () {
        bus.emitSignal(path: path, interface: 'org.freedesktop.portal.Request', name: 'Response', values: [
          DBusUint32(r),
          DBusDict.stringVariant({
            if (colour case (final a, final b, final c)) 'color': DBusStruct([DBusDouble(a), DBusDouble(b), DBusDouble(c)]),
          }),
        ]);
      });
    }
    return DBusMethodSuccessResponse([path]);
  }
}

void main() {
  late DBusServer server;
  late DBusClient portalSide, appSide;
  Future<void> start({int? response, (double, double, double)? colour}) async {
    server = DBusServer();
    final address = await server.listenAddress(DBusAddress.unix(dir: Directory.systemTemp));
    portalSide = DBusClient(address);
    appSide = DBusClient(address);
    await portalSide.requestName('org.freedesktop.portal.Desktop');
    await portalSide.registerObject(FakePortal(portalSide, response: response, colour: colour));
  }

  tearDown(() async {
    await appSide.close();
    await portalSide.close();
    await server.close();
  });

  test("a pick returns the portal's colour (P07-08, PN-10)", () async {
    await start(response: 0, colour: (233 / 255, 86 / 255, 120 / 255));
    expect(await pickColour(appSide), const Color(0xFFE95678));
  });

  test('a cancel (1) or an ended request (2) is null', () async {
    await start(response: 1);
    expect(await pickColour(appSide), isNull);
  });

  test('no answer by the timeout is null', () async {
    await start();
    expect(await pickColour(appSide, timeout: const Duration(milliseconds: 100)), isNull);
  });

  test("v0.4.2's lower-case hex", () {
    expect(pickedHex(const Color(0xFFE95678)), '#e95678');
  });
}
