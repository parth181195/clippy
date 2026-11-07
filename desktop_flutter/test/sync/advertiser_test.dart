import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/sync/advertiser.dart';
import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';

/// Avahi's Server and EntryGroup, enough to record what Clippy asks.
class FakeAvahi {
  FakeAvahi(this.client, {this.collide = const {}});
  final DBusClient client;
  final Set<String> collide;
  final calls = <String>[];
  final services = <({String name, String type, int port, List<String> txt})>[];
  var groups = 0;

  Future<void> register() async {
    await client.requestName('org.freedesktop.Avahi');
    await client.registerObject(_Server(this));
  }
}

class _Server extends DBusObject {
  _Server(this.f) : super(DBusObjectPath('/'));
  final FakeAvahi f;
  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    f.calls.add(call.name);
    switch (call.name) {
      case 'EntryGroupNew':
        final g = _Group(f, DBusObjectPath('/Client1/EntryGroup${++f.groups}'));
        await f.client.registerObject(g);
        return DBusMethodSuccessResponse([g.path]);
      case 'GetAlternativeServiceName':
        return DBusMethodSuccessResponse([DBusString('${call.values[0].asString()} #2')]);
    }
    return DBusMethodErrorResponse.unknownMethod();
  }
}

class _Group extends DBusObject {
  _Group(this.f, super.path);
  final FakeAvahi f;
  String? _name;
  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    f.calls.add(call.name);
    switch (call.name) {
      case 'AddService':
        final v = call.values;
        _name = v[3].asString();
        f.services.add((
          name: _name!,
          type: v[4].asString(),
          port: v[7].asUint16(),
          txt: [for (final t in v[8].asArray()) utf8.decode(t.asByteArray().toList())],
        ));
        expect((v[0].asInt32(), v[1].asInt32(), v[2].asUint32(), v[5].asString(), v[6].asString()), (-1, -1, 0, '', ''));
        return DBusMethodSuccessResponse();
      case 'Commit':
        if (f.collide.contains(_name)) {
          Future<void>.delayed(const Duration(milliseconds: 10),
              () => emitSignal('org.freedesktop.Avahi.EntryGroup', 'StateChanged', [const DBusInt32(3), const DBusString('')]));
        }
        return DBusMethodSuccessResponse();
      case 'Free':
        return DBusMethodSuccessResponse();
    }
    return DBusMethodErrorResponse.unknownMethod();
  }
}

void main() {
  late DBusServer server;
  late DBusAddress address;
  final clients = <DBusClient>[];
  setUp(() async {
    server = DBusServer();
    address = await server.listenAddress(DBusAddress.unix(dir: Directory.systemTemp));
  });
  tearDown(() async {
    for (final c in clients) {
      await c.close();
    }
    clients.clear();
    await server.close();
  });
  DBusClient bus() => DBusClient(address);
  Future<FakeAvahi> avahi({Set<String> collide = const {}}) async {
    final c = bus();
    clients.add(c);
    final f = FakeAvahi(c, collide: collide);
    await f.register();
    return f;
  }

  Future<void> until(bool Function() ok) async {
    for (var i = 0; i < 200 && !ok(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  test("publishes v0.4.2's service; Free on stop", () async {
    final f = await avahi();
    final a = AvahiAdvertiser(systemBus: bus);
    expect(await a.start(name: 'clippy-desktop', deviceId: 'clippy-desktop', port: 43117, version: '0.5.0'), true);
    final s = f.services.single;
    expect((s.name, s.type, s.port), ('clippy-desktop', '_clippy._tcp', 43117));
    expect(s.txt, ['device_id=clippy-desktop', 'version=0.5.0']);
    expect(f.calls, ['EntryGroupNew', 'AddService', 'Commit']);
    expect(a.active, true);
    await a.stop();
    expect((f.calls.last, a.active), ('Free', false));
  });

  test("a name another host has: Avahi's alternative, added again", () async {
    final f = await avahi(collide: {'Pixel 8'});
    final a = AvahiAdvertiser(systemBus: bus);
    await a.start(name: 'Pixel 8', deviceId: 'clippy-desktop', port: 43117, version: '0.5.0');
    await until(() => f.services.length == 2);
    expect([for (final s in f.services) s.name], ['Pixel 8', 'Pixel 8 #2']);
    // The clashing group is freed before the new one (M5 review M8).
    expect(f.calls.sublist(f.calls.indexOf('GetAlternativeServiceName')),
        ['GetAlternativeServiceName', 'Free', 'EntryGroupNew', 'AddService', 'Commit']);
    await a.stop();
  });

  test('a name is cut to 63 bytes on a character, never left empty', () {
    expect(mdnsName('Pixel 8'), 'Pixel 8');
    expect(utf8.encode(mdnsName('é' * 40)).length, 62); // 31 two-byte characters
    expect(mdnsName('a' * 70), 'a' * 63);
    expect(mdnsName('   '), 'clippy-desktop');
  });

  test('no Avahi: false within 2 s, no throw', () async {
    final a = AvahiAdvertiser(systemBus: bus);
    final t = Stopwatch()..start();
    expect(await a.start(name: 'x', deviceId: 'x', port: 43117, version: '0.5.0'), false);
    expect(t.elapsed, lessThan(const Duration(seconds: 2)));
    expect(a.active, false);
    await a.stop();
  });

  test('Avahi restarting gets the service again', () async {
    final first = await avahi();
    final a = AvahiAdvertiser(systemBus: bus);
    await a.start(name: 'clippy-desktop', deviceId: 'd', port: 43117, version: '0.5.0');
    await first.client.close();
    clients.remove(first.client);
    final second = await avahi();
    await until(() => second.services.isNotEmpty);
    expect(second.services.single.name, 'clippy-desktop');
    await a.stop();
  });
}
