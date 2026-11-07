import 'dart:async';

import 'package:clippy_desktop/shell/app_service.dart';
import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';

String sig(DBusIntrospectMethod m) =>
    m.args.where((a) => a.direction == DBusArgumentDirection.in_).map((a) => a.type.value).join();

void main() {
  final calls = <String>[];
  final handlers = AppHandlers(
    onToggle: () => calls.add('toggle'),
    onShow: () => calls.add('show'),
    onHide: () => calls.add('hide'),
    onPasteLast: () => calls.add('pasteLast'),
    onToggleIncognito: () => calls.add('incognito'),
    onSetFocusedApp: (id) => calls.add('focused:$id'),
    onPickColor: () => calls.add('pick'),
    onClipboardChanged: () => calls.add('changed'),
    onScreenSharing: (on) => calls.add('sharing:$on'),
    onOpenCodes: () => calls.add('codes'),
    onTakeScreenshot: () => calls.add('screenshot'),
    onQuit: () => calls.add('quit'),
  );

  test('exports exactly the v0.4.2 io.clippy.App methods plus TakeScreenshot()', () {
    final iface = ClippyAppService(Future.value(handlers)).introspect().single;
    expect(iface.name, 'io.clippy.App');
    expect(iface.methods.map((m) => '${m.name}(${sig(m)})'), unorderedEquals([
      'TogglePanel()', 'Show()', 'Hide()', 'PasteLast()', 'ToggleIncognito()', 'SetFocusedApp(s)',
      'PickColor()', 'ClipboardChanged()', 'SetScreenSharing(b)', 'OpenCodes()', 'Quit()',
      'TakeScreenshot()', // M6, additive
    ]));
  });

  test('calls reach their handlers with their arguments', () async {
    calls.clear();
    final s = ClippyAppService(Future.value(handlers));
    Future<void> call(String name, [List<DBusValue> values = const []]) =>
        s.handleMethodCall(DBusMethodCall(sender: ':1.9', interface: 'io.clippy.App', name: name, values: values));
    await call('SetFocusedApp', [const DBusString('kitty')]);
    await call('SetScreenSharing', [const DBusBoolean(true)]);
    await call('ClipboardChanged');
    await call('TogglePanel');
    await call('TakeScreenshot');
    expect(calls, ['focused:kitty', 'sharing:true', 'changed', 'toggle', 'screenshot']);
  });

  test('Quit replies before it quits', () async {
    calls.clear();
    final reply = await ClippyAppService(Future.value(handlers))
        .handleMethodCall(DBusMethodCall(sender: ':1.9', interface: 'io.clippy.App', name: 'Quit'));
    expect(reply, isA<DBusMethodSuccessResponse>());
    expect(calls, isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(calls, ['quit']);
  });

  // Plan 1 deferred minor: a call between claiming the name and the panel
  // existing used to fail; it now waits for start-up to finish.
  test('a call that arrives before start-up finishes runs once the handlers are ready', () async {
    calls.clear();
    final ready = Completer<AppHandlers>();
    final s = ClippyAppService(ready.future);
    final reply = s.handleMethodCall(DBusMethodCall(sender: ':1.9', interface: 'io.clippy.App', name: 'Show'));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(calls, isEmpty);
    ready.complete(handlers);
    expect(await reply, isA<DBusMethodSuccessResponse>());
    expect(calls, ['show']);
  });
}
