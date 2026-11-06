import 'package:flutter/foundation.dart';

/// A screen cast or remote-desktop session is running (the extension's
/// SetScreenSharing, P06-12). Secrets can't be revealed while it's true, and
/// 2FA codes mask (roadmap M4). Without the extension it stays false (PN-07).
final screenSharing = ValueNotifier(false);
