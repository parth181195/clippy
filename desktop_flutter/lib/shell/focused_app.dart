import 'dart:io';

/// The app that has focus (v0.4.2 `focused-app.ts`). On Wayland the GNOME
/// extension pushes it; a push is trusted for 5 s, then `xdotool` (XWayland
/// windows only) is the fallback.
class FocusedApp {
  FocusedApp({DateTime Function()? clock, String? Function()? fallback})
      : _clock = clock ?? DateTime.now,
        _fallback = fallback ?? _xdotool;

  final DateTime Function() _clock;
  final String? Function() _fallback;
  ({String id, DateTime at})? _shell;

  /// The last focused app that isn't Clippy itself: where a paste goes.
  String? lastExternal;

  static final _clippy = RegExp('clippy', caseSensitive: false);

  void pushFromShell(String appId) {
    _shell = (id: appId, at: _clock());
    if (appId.isNotEmpty && !_clippy.hasMatch(appId)) lastExternal = appId;
  }

  String? current() {
    final s = _shell;
    if (s != null && _clock().difference(s.at) < const Duration(seconds: 5)) {
      return s.id.isEmpty ? null : s.id;
    }
    return _fallback();
  }

  static String? _xdotool() {
    try {
      final r = Process.runSync('timeout', ['0.2', 'xdotool', 'getactivewindow', 'getwindowname']);
      final out = (r.stdout as String).trim();
      return r.exitCode == 0 && out.isNotEmpty ? out : null;
    } catch (_) {
      return null;
    }
  }
}
