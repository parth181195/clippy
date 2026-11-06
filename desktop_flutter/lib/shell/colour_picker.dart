import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:dbus/dbus.dart';
import 'package:flutter/painting.dart';

import '../app/mem.dart' show logLine;
import '../data/clip.dart';
import '../data/clippy_db.dart';
import '../panel/panel_model.dart';

const _portal = 'org.freedesktop.portal.Desktop';
const _request = 'org.freedesktop.portal.Request';

/// The screen colour picker through the XDG desktop portal (P07-08, PN-10):
/// GNOME shows its own loupe. Null when cancelled, unanswered within
/// [timeout], or when there's no portal.
Future<Color?> pickColour(DBusClient bus, {Duration timeout = const Duration(seconds: 60)}) async {
  final token = 'clippy${math.Random().nextInt(1 << 30)}';
  // Listening before the call, so a quick Response can't be missed.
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
        .callMethod('org.freedesktop.portal.Screenshot', 'PickColor', [
      const DBusString(''),
      DBusDict.stringVariant({'handle_token': DBusString(token)}),
    ], replySignature: DBusSignature('o'));
    handle = reply.values.first.asObjectPath();
    for (final s in early) {
      if (s.path == handle && !answer.isCompleted) answer.complete(s);
    }
    final signal = await answer.future.timeout(timeout);
    final code = signal.values[0].asUint32();
    if (code != 0) return null; // 1 cancelled, 2 ended
    final results = signal.values[1].asStringVariantDict();
    final rgb = results['color']?.asStruct();
    if (rgb == null || rgb.length < 3) return null;
    int ch(DBusValue v) => (v.asDouble() * 255).round().clamp(0, 255);
    return Color.fromARGB(255, ch(rgb[0]), ch(rgb[1]), ch(rgb[2]));
  } on TimeoutException {
    return null;
  } catch (e) {
    logLine('colour picker: $e');
    return null;
  } finally {
    await sub.cancel();
  }
}

/// v0.4.2's form: `#rrggbb`, lower case, so a colour picked in either app
/// dedupes to the same clip.
String pickedHex(Color c) => '#${[c.r, c.g, c.b].map((v) => (v * 255).round().toRadixString(16).padLeft(2, '0')).join()}';

/// A pick, from the panel or by the chord and D-Bus (P07-09, P07-10).
class PickFlow {
  PickFlow({
    required this.db,
    required this.model,
    required this.pick,
    required this.hide,
    required this.show,
    required this.sound,
    this.nowMs,
  });

  final ClippyDb db;
  final PanelModel model;
  final Future<Color?> Function() pick;
  final Future<void> Function() hide, show;
  final void Function() sound;
  final int Function()? nowMs;

  /// Stores a picked colour as a colour clip from "color picker"; one that's
  /// already there moves to the top. Returns its id.
  int store(Color c) {
    final hex = pickedHex(c);
    final now = nowMs?.call() ?? DateTime.now().millisecondsSinceEpoch;
    final r = db.insertClip(
        type: ContentType.color, content: utf8.encode(hex), mime: 'text/plain', preview: hex, sourceApp: 'color picker',
        nowMs: now);
    if (!r.wasNew) db.bumpClip(r.id, now);
    return r.id;
  }

  Future<int?> _pickAndStore() async {
    final c = await pick();
    if (c == null) return null;
    final id = store(c);
    sound();
    model.onNewClip(id);
    return id;
  }

  /// Ctrl+K's "Pick colour from screen" and colour detail's "Pick another":
  /// the panel steps aside for the loupe and comes back with the colour.
  Future<void> fromPanel() async {
    if (_busy) return; // a second click while the loupe is up
    _busy = true;
    final inDetail = model.view == PanelScreen.colour;
    model.showToast('Pick a colour from the screen…');
    await hide();
    int? id;
    try {
      id = await _pickAndStore();
      // "Pick another" comes back on the new colour's detail.
      if (id != null && inDetail) model.openColour(id);
    } finally {
      _busy = false;
      await show(); // whatever happened, the panel comes back
    }
    if (id != null) model.showToast('Picked ${db.summaryOf(id)?.preview ?? ''}');
  }

  bool _busy = false;

  /// The chord or D-Bus PickColor: stored, but the panel isn't opened.
  Future<void> fromShortcut() => _pickAndStore();
}
