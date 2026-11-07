import 'dart:async';
import 'dart:math' as math;

import 'package:dbus/dbus.dart';

import '../app/mem.dart' show logLine;

const _portal = 'org.freedesktop.portal.Desktop';
const _request = 'org.freedesktop.portal.Request';

/// A portal's answer: `code` 0 is success, 1 cancelled, 2 ended otherwise.
class PortalAnswer {
  const PortalAnswer(this.code, this.results);
  final int code;
  final Map<String, DBusValue> results;
}

/// One XDG desktop portal round trip: the call, then its Request's
/// Response. Listening starts before the call, so a Response that beats the
/// call's reply isn't missed. Null when there's no portal, or no answer
/// within [timeout] (then the Request is closed).
Future<PortalAnswer?> portalRequest(DBusClient bus,
    {required String interface,
    required String method,
    required List<DBusValue> args,
    required Map<String, DBusValue> options,
    required Duration timeout}) async {
  final token = 'clippy${math.Random().nextInt(1 << 30)}';
  final responses = DBusSignalStream(bus, sender: _portal, interface: _request, name: 'Response');
  final answer = Completer<DBusSignal>();
  DBusObjectPath? handle;
  final early = <DBusSignal>[];
  final sub = responses.listen((s) {
    if (handle == null) {
      early.add(s);
    } else if (s.path == handle && !answer.isCompleted) {
      answer.complete(s);
    }
  });
  try {
    final reply = await DBusRemoteObject(bus, name: _portal, path: DBusObjectPath('/org/freedesktop/portal/desktop'))
        .callMethod(interface, method, [
      ...args,
      DBusDict.stringVariant({...options, 'handle_token': DBusString(token)}),
    ], replySignature: DBusSignature('o'));
    handle = reply.values.first.asObjectPath();
    for (final s in early) {
      if (s.path == handle && !answer.isCompleted) answer.complete(s);
    }
    final signal = await answer.future.timeout(timeout);
    return PortalAnswer(signal.values[0].asUint32(), signal.values[1].asStringVariantDict());
  } on TimeoutException {
    final h = handle;
    if (h != null) {
      unawaited(DBusRemoteObject(bus, name: _portal, path: h).callMethod(_request, 'Close', const []).then((_) {},
          onError: (_) {}));
    }
    return null;
  } catch (e) {
    logLine('portal $method: ${e.runtimeType}');
    return null;
  } finally {
    await sub.cancel();
  }
}
