/// A clip starting with "-" would reach an action's command as an option
/// (v0.4.2 passed it as-is; plan 8 Call 3). The first run asks; the same
/// action on the same clip within [window] goes ahead, once. Adding "--"
/// instead would break commands that don't take it, such as xdg-open.
class DashGuard {
  DashGuard({DateTime Function()? now, this.window = const Duration(seconds: 10)}) : _now = now ?? DateTime.now;

  final DateTime Function() _now;
  final Duration window;
  ({int clip, int action, DateTime at})? _asked;

  /// Whether [content] may go to the command now. False means ask first.
  bool allows(int clipId, int actionId, String content) {
    if (!content.trimLeft().startsWith('-')) return true;
    final now = _now();
    final asked = _asked;
    if (asked != null && asked.clip == clipId && asked.action == actionId && now.difference(asked.at) <= window) {
      _asked = null;
      return true;
    }
    _asked = (clip: clipId, action: actionId, at: now);
    return false;
  }
}

/// The toast that asks (warn tone).
String dashQuestion(String label) => '“$label” would take this clip as an option. Run it again to go ahead.';
