import 'dart:async';

import 'package:flutter/foundation.dart';

import 'mem.dart' show logLine;

/// "4:12": minutes, then seconds.
String countdown(Duration d) {
  final s = d.inSeconds.clamp(0, 1 << 30);
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

/// Incognito (P06-01–P06-04): nothing is captured while it's on. It turns
/// itself off after [autoOff], read each time it turns on (plan 3 Call 1),
/// and it lives in memory only, so every launch starts with it off.
class Incognito extends ChangeNotifier {
  Incognito({required Duration Function() autoOff, DateTime Function()? now})
      : _autoOff = autoOff,
        _now = now;

  final Duration Function() _autoOff;

  /// Tests give a clock; the app counts on a monotonic stopwatch, the same
  /// clock as the timer, so a suspend can't make them disagree.
  final DateTime Function()? _now;
  final _watch = Stopwatch();
  DateTime? _endsAt;
  Duration? _length;
  Timer? _timer;

  bool get on => _length != null;

  /// Time left before capture resumes; null when off.
  Duration? get remaining {
    final length = _length;
    if (length == null) return null;
    final now = _now;
    final left = now != null ? _endsAt!.difference(now()) : length - _watch.elapsed;
    return left.isNegative ? Duration.zero : left;
  }

  void toggle() => on ? resume() : _start();

  void _start() {
    final d = _autoOff();
    _length = d;
    _endsAt = _now?.call().add(d);
    _watch
      ..reset()
      ..start();
    _timer?.cancel();
    _timer = Timer(d, resume);
    logLine('[incognito] on for ${d.inSeconds} s');
    notifyListeners();
  }

  /// Capture resumes: Resume capture, the toggle, or the auto-off.
  void resume() {
    if (!on) return;
    _timer?.cancel();
    _timer = null;
    _endsAt = null;
    _length = null;
    _watch.stop();
    logLine('[incognito] off');
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
