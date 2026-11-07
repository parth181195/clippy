import 'dart:async';

import 'package:dbus/dbus.dart';

import '../app/mem.dart' show logLine;

const appBusName = 'io.clippy.App';
const appObjectPath = '/io/clippy/App';

/// What each `io.clippy.App` method does. The GNOME extension and the custom
/// shortcuts call these exactly as they call Electron v0.4.2 (spec §5.1).
class AppHandlers {
  const AppHandlers({
    required this.onToggle,
    required this.onShow,
    required this.onHide,
    required this.onPasteLast,
    required this.onToggleIncognito,
    required this.onSetFocusedApp,
    required this.onPickColor,
    required this.onClipboardChanged,
    required this.onScreenSharing,
    required this.onOpenCodes,
    this.onTakeScreenshot,
    required this.onQuit,
  });

  final void Function() onToggle;
  final void Function() onShow;
  final void Function() onHide;
  final void Function() onPasteLast;
  final void Function() onToggleIncognito;
  final void Function(String appId) onSetFocusedApp;
  final void Function() onPickColor;
  final void Function() onClipboardChanged;
  final void Function(bool on) onScreenSharing;
  final void Function() onOpenCodes;

  /// M6 (additive): the top-bar menu's "Take screenshot…" and the chord.
  final void Function()? onTakeScreenshot;
  final void Function() onQuit;
}

DBusIntrospectMethod _method(String name, [String? arg, String? argName]) => DBusIntrospectMethod(name, args: [
      if (arg != null) DBusIntrospectArgument(DBusSignature(arg), DBusArgumentDirection.in_, name: argName),
    ]);

/// `io.clippy.App` at `/io/clippy/App`: v0.4.2's contract, plus M6's
/// TakeScreenshot (additive: the top-bar menu shows it only when listed).
///
/// It's exported as soon as the name is claimed; a call that arrives before
/// start-up has built the panel waits for [handlers] instead of failing
/// (plan 1 deferred minor).
class ClippyAppService extends DBusObject {
  ClippyAppService(this._handlers) : super(DBusObjectPath(appObjectPath));

  final Future<AppHandlers> _handlers;

  @override
  List<DBusIntrospectInterface> introspect() => [
        DBusIntrospectInterface(appBusName, methods: [
          _method('TogglePanel'),
          _method('Show'),
          _method('Hide'),
          _method('PasteLast'),
          _method('ToggleIncognito'),
          _method('SetFocusedApp', 's', 'appId'),
          _method('PickColor'),
          _method('ClipboardChanged'),
          _method('SetScreenSharing', 'b', 'on'),
          _method('OpenCodes'),
          _method('TakeScreenshot'),
          _method('Quit'),
        ]),
      ];

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall methodCall) async {
    final call = methodCall;
    if (call.interface != appBusName) return DBusMethodErrorResponse.unknownInterface();
    final values = call.values;
    final h = await _handlers;
    void quiet(void Function() f) => f(); // SetFocusedApp and ClipboardChanged are chatty: no log
    void logged(void Function() f) {
      logLine('dbus ${call.name} called');
      f();
    }

    switch ((call.name, call.signature.value)) {
      case ('TogglePanel', ''):
        logged(h.onToggle);
      case ('Show', ''):
        logged(h.onShow);
      case ('Hide', ''):
        logged(h.onHide);
      case ('PasteLast', ''):
        logged(h.onPasteLast);
      case ('ToggleIncognito', ''):
        logged(h.onToggleIncognito);
      case ('SetFocusedApp', 's'):
        quiet(() => h.onSetFocusedApp(values.first.asString()));
      case ('PickColor', ''):
        logged(h.onPickColor);
      case ('ClipboardChanged', ''):
        quiet(h.onClipboardChanged);
      case ('SetScreenSharing', 'b'):
        logged(() => h.onScreenSharing(values.first.asBoolean()));
      case ('OpenCodes', ''):
        logged(h.onOpenCodes);
      case ('TakeScreenshot', ''):
        logged(h.onTakeScreenshot ?? () {});
      case ('Quit', ''):
        // Reply first, then quit, so the caller (the top-bar menu) gets an answer.
        logLine('dbus Quit called');
        Timer(const Duration(milliseconds: 50), h.onQuit);
      default:
        return DBusMethodErrorResponse.unknownMethod();
    }
    return DBusMethodSuccessResponse();
  }
}

/// Claims `io.clippy.App`. If another Clippy (Flutter or Electron) already
/// owns it, returns false: this process must then exit without touching the
/// database (Review Focus 3). Unless [hidden] (an autostart launch), it first
/// asks the running one to show its panel (v0.4.2 second-instance, PX-01).
Future<bool> claimAppName(DBusClient bus, {bool hidden = false}) async {
  final reply = await bus.requestName(appBusName, flags: {DBusRequestNameFlag.doNotQueue});
  if (reply == DBusRequestNameReply.primaryOwner || reply == DBusRequestNameReply.alreadyOwner) return true;
  if (hidden) return false;
  try {
    await DBusRemoteObject(bus, name: appBusName, path: DBusObjectPath(appObjectPath))
        .callMethod(appBusName, 'Show', const [], replySignature: DBusSignature(''))
        .timeout(const Duration(seconds: 2));
  } catch (_) {}
  return false;
}
