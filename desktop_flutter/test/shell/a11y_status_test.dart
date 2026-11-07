import 'dart:io';

import 'package:clippy_desktop/shell/a11y_status.dart';
import 'package:dbus/dbus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// at-spi-bus-launcher's org.a11y.Status, enough to read and watch.
class _Status extends DBusObject {
  _Status({this.enabled = false}) : super(DBusObjectPath('/org/a11y/bus'));
  bool enabled, screenReader = false;

  Map<String, DBusValue> get _props => {'IsEnabled': DBusBoolean(enabled), 'ScreenReaderEnabled': DBusBoolean(screenReader)};

  @override
  Future<DBusMethodResponse> getAllProperties(String interface) async =>
      interface == a11yStatusInterface ? DBusGetAllPropertiesResponse(_props) : DBusMethodErrorResponse.unknownInterface();

  @override
  Future<DBusMethodResponse> getProperty(String interface, String name) async =>
      interface == a11yStatusInterface && _props.containsKey(name)
          ? DBusGetPropertyResponse(_props[name]!)
          : DBusMethodErrorResponse.unknownProperty();

  Future<void> set({bool? enabled, bool? screenReader}) {
    this.enabled = enabled ?? this.enabled;
    this.screenReader = screenReader ?? this.screenReader;
    return emitPropertiesChanged(a11yStatusInterface, changedProperties: {
      if (enabled != null) 'IsEnabled': DBusBoolean(enabled),
      if (screenReader != null) 'ScreenReaderEnabled': DBusBoolean(screenReader),
    });
  }
}

void main() {
  late DBusServer server;
  late DBusClient launcher, appSide;
  setUp(() async {
    server = DBusServer();
    final address = await server.listenAddress(DBusAddress.unix(dir: Directory.systemTemp));
    launcher = DBusClient(address);
    appSide = DBusClient(address);
  });
  tearDown(() async {
    await appSide.close();
    await launcher.close();
    await server.close();
  });

  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 100 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  test('off while neither is set; on for a screen reader or toolkit accessibility; follows changes live', () async {
    final status = _Status();
    await launcher.requestName('org.a11y.Bus');
    await launcher.registerObject(status);
    final a11y = await A11yStatus.watch(appSide);
    expect(a11y.active.value, false);

    await status.set(screenReader: true);
    await until(() => a11y.active.value);
    expect(a11y.active.value, true);

    await status.set(enabled: true, screenReader: false);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(a11y.active.value, true, reason: 'IsEnabled alone keeps it on');

    await status.set(enabled: false);
    await until(() => !a11y.active.value);
    expect(a11y.active.value, false);
    await a11y.close();
  });

  test('on at start when the launcher already says so', () async {
    await launcher.requestName('org.a11y.Bus');
    await launcher.registerObject(_Status(enabled: true));
    final a11y = await A11yStatus.watch(appSide);
    expect(a11y.active.value, true);
    await a11y.close();
  });

  test('no accessibility bus: off, without an error', () async {
    final a11y = await A11yStatus.watch(appSide);
    expect(a11y.active.value, false);
    await a11y.close();
  });

  testWidgets('SemanticsGate: no semantics below it while off; all of it once on', (tester) async {
    final handle = tester.ensureSemantics();
    final on = ValueNotifier(false);
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => SemanticsGate(active: on, child: child!),
      home: const Scaffold(body: Text('Search 501 clips')),
    ));
    expect(find.semantics.byLabel('Search 501 clips'), findsNothing);
    on.value = true;
    await tester.pump();
    expect(find.semantics.byLabel('Search 501 clips'), findsOneWidget);
    on.value = false;
    await tester.pump();
    expect(find.semantics.byLabel('Search 501 clips'), findsNothing);
    handle.dispose();
  });
}
