import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:path/path.dart' as p;

import '../app/mem.dart' show logLine;
import '../capture/secret.dart';
import '../data/clip.dart';
import '../data/settings.dart';

/// Starts a program and says whether it could: false when it's missing.
typedef Spawn = Future<bool> Function(String exe, List<String> args);
typedef Notify = Future<void> Function(String title, String body);

/// v0.4.2's notification titles (P10-03), with British spelling.
String captureTitle(ContentType t) => switch (t) {
      ContentType.text => 'Text captured',
      ContentType.link => 'Link captured',
      ContentType.code => 'Code captured',
      ContentType.color => 'Colour captured',
      ContentType.emoji => 'Emoji captured',
      ContentType.image => 'Image captured',
      ContentType.file => 'File path captured',
    };

/// The bundled copy sound, inside the release bundle.
String bundledCopySound() =>
    p.join(p.dirname(Platform.resolvedExecutable), 'data', 'flutter_assets', 'assets', 'sounds', 'copy.ogg');

/// Starts [exe] detached; false when it isn't installed.
Future<bool> startDetached(String exe, List<String> args) async {
  try {
    await Process.start(exe, args, mode: ProcessStartMode.detached);
    return true;
  } on ProcessException {
    return false;
  }
}

/// A desktop notification over `org.freedesktop.Notifications`, silent.
Notify dbusNotify(DBusClient bus) => (title, body) async {
      try {
        await DBusRemoteObject(bus, name: 'org.freedesktop.Notifications', path: DBusObjectPath('/org/freedesktop/Notifications'))
            .callMethod('org.freedesktop.Notifications', 'Notify', [
          const DBusString('Clippy'),
          const DBusUint32(0),
          const DBusString('clippy'),
          DBusString(title),
          DBusString(body),
          DBusArray.string(const []),
          DBusDict.stringVariant({'suppress-sound': const DBusBoolean(true)}),
          const DBusInt32(-1),
        ], replySignature: DBusSignature('u'));
      } catch (e) {
        logLine('notification: $e');
      }
    };

/// The sound and the notification for a new capture (P10-01–P10-04, P01-18).
/// Both read the settings each time, so the switches apply live.
class CopyFeedback {
  CopyFeedback({required Settings Function() settings, required this.soundFile, Spawn? spawn, Notify? notify})
      : _settings = settings,
        _spawn = spawn ?? startDetached,
        _notify = notify;

  final Settings Function() _settings;
  final String soundFile;
  final Spawn _spawn;
  final Notify? _notify;

  /// A new local capture: the sound and, if on, a notification. Phone clips,
  /// edits and merges don't come through here.
  Future<void> captured(ContentType type, String preview) async {
    final s = _settings();
    if (s.soundOnCopy) await _play();
    if (s.notificationsOnCopy) {
      // A secret's notification would sit in GNOME's list: say Hidden.
      final secret = (type == ContentType.text || type == ContentType.code) && looksSecret(preview);
      final body = secret ? 'Hidden' : (preview.length > 140 ? preview.substring(0, 140) : preview);
      await _notify?.call(captureTitle(type), body);
    }
  }

  /// A picked colour: the sound only (P10-01).
  Future<void> picked() async {
    if (_settings().soundOnCopy) await _play();
  }

  /// The theme's "message" sound, as Pano plays it; then the bundled sound
  /// through PulseAudio or PipeWire, then ALSA (P10-02).
  Future<void> _play() async {
    if (await _spawn('canberra-gtk-play', ['-i', 'message'])) return;
    if (await _spawn('paplay', [soundFile])) return;
    await _spawn('aplay', [soundFile]);
  }
}
