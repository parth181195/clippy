import 'dart:io';

/// The app that has focus (v0.4.2 `focused-app.ts`). On Wayland the GNOME
/// extension reports it on every focus change, so its last report stays true
/// until the next one. v0.4.2 trusted it for only 5 s, which let an excluded
/// app's copies through after a long look (final review, Important 6).
/// `xdotool` (XWayland windows only) decides until the first report.
class FocusedApp {
  FocusedApp({String? Function()? fallback}) : _fallback = fallback ?? _xdotool;

  final String? Function() _fallback;
  String? _shell;

  /// The last focused app that isn't Clippy itself: where a paste goes.
  String? lastExternal;

  static final _clippy = RegExp('clippy', caseSensitive: false);

  void pushFromShell(String appId) {
    _shell = appId;
    if (appId.isNotEmpty && !_clippy.hasMatch(appId)) lastExternal = appId;
  }

  String? current() {
    final s = _shell;
    if (s != null) return s.isEmpty ? null : s;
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
