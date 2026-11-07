/// What a capture gave (plan 6 Call 1).
sealed class ShotResult {
  const ShotResult();
}

/// A PNG on disk: GNOME's saved file ([temporary] false), or a temp file.
class ShotTaken extends ShotResult {
  const ShotTaken(this.path, {this.temporary = false});
  final String path;
  final bool temporary;
}

class ShotCancelled extends ShotResult {
  const ShotCancelled();
}

class ShotFailed extends ShotResult {
  const ShotFailed(this.reason);
  final String reason;
}

/// Where a screenshot comes from.
abstract interface class ShotSource {
  /// Whether a capture also puts the raw shot on the clipboard (the portal
  /// does, through GNOME), so the watcher must hold image reads meanwhile.
  bool get leavesClipboardCopy;
  Future<ShotResult> capture();
}
