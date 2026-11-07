import 'dart:async';


import '../app/mem.dart' show logLine;
import 'clipboard_channel.dart';

/// A clip the watcher saw.
sealed class CapturedClip {
  const CapturedClip();
}

class CapturedText extends CapturedClip {
  const CapturedText(this.text, this.mime);
  final String text;
  final String mime;
}

class CapturedImage extends CapturedClip {
  const CapturedImage(this.image);
  final ImageRead image;
}

/// The clipboard target KeePassXC, Bitwarden, KDE and others set on secrets.
const sensitiveTarget = 'x-kde-passwordManagerHint';

/// Watches the clipboard (v0.4.2 `clipboard-poll.ts` semantics, event-driven).
///
/// Text is read on every change event and by a text-only poll. Images are
/// read only on a change event or [markChanged] (the extension's
/// ClipboardChanged), never on a timer (spec §5.5 rule 2). Nothing Clippy
/// wrote itself is ever read (Review Focus 1).
///
/// Reads run one at a time, and at most one waits behind the running one
/// (plan 8 Call 1): a stuck owner (an INCR transfer that never ends) can't
/// pile reads up. Every channel call times out, after [callTimeout] or, for
/// an image, [imageTimeout]; until the call that timed out answers, poll
/// ticks are skipped, while a change event still reads.
class ClipboardWatcher {
  ClipboardWatcher(
    this._ch, {
    required bool Function() isPaused,
    required bool Function() skipSensitive,
    Duration textPoll = const Duration(milliseconds: 300),
    this.callTimeout = const Duration(seconds: 5),
    this.imageTimeout = const Duration(seconds: 15),
  })  : _isPaused = isPaused,
        _skipSensitive = skipSensitive {
    _sub = _ch.changes.listen((c) {
      if (!c.ownedByUs) _enqueue(withImage: c.targets.any((t) => t.startsWith('image/')));
    });
    _poll = Timer.periodic(textPoll, (_) => _enqueue(withImage: false, tick: true));
    // What's on the clipboard at launch, image included (v0.4.2's first poll).
    _enqueue(withImage: true);
  }

  final ClipboardChannel _ch;
  final Duration callTimeout, imageTimeout;
  final bool Function() _isPaused;
  final bool Function() _skipSensitive;
  final _clips = StreamController<CapturedClip>.broadcast();
  late final StreamSubscription<ClipboardChange> _sub;
  late final Timer _poll;
  Future<void> _queue = Future.value();
  String? _lastText;
  String? _lastImageHash;
  final _ignored = <String>{};

  Stream<CapturedClip> get clips => _clips.stream;

  /// The shell saw a new clipboard owner: read now, images included.
  void markChanged() => _enqueue(withImage: true);

  /// Treat [text] as already seen once (a 2FA code Clippy is about to write).
  void ignoreText(String text) => _ignored.add(text);

  ImageHold? _hold;
  ({(int, int) size, DateTime until, ImageHold hold})? _skipShot;

  /// Done when every read queued so far is (a held image's included): a
  /// quick Esc waits for it before deciding what to keep (M6 review I4).
  Future<void> get idle => _queue;

  /// The capture is over: a same-size image from now on is the person's own.
  void cancelShotSkip() => _skipShot = null;

  /// A portal screenshot is about to start (plan 6 Call 2): GNOME puts the
  /// raw shot on the clipboard, usually before the portal answers. Image
  /// reads wait until [ImageHold.end]; text is read as usual.
  ImageHold holdImages({Duration maxHold = const Duration(minutes: 5), Duration grace = const Duration(seconds: 2)}) {
    _hold?.end();
    return _hold = ImageHold._(this, maxHold, grace);
  }

  void dispose() {
    _poll.cancel();
    _sub.cancel();
    _clips.close();
  }

  // The read waiting behind the running one, if any: a later request only
  // widens it. [skipCurrent] starts a new epoch, so a read queued before it
  // (while paused) never runs after resuming.
  bool _waiting = false, _waitingWithImage = false, _waitingForEvent = false;
  int _epoch = 0;

  /// Calls that timed out and haven't answered yet.
  int _hung = 0;

  void _enqueue({required bool withImage, bool tick = false}) {
    if (tick && _hung > 0) return;
    _waitingWithImage |= withImage;
    _waitingForEvent |= !tick;
    if (_waiting) return;
    _waiting = true;
    final epoch = _epoch;
    _queue = _queue.then((_) {
      if (epoch != _epoch) return null;
      final image = _waitingWithImage, event = _waitingForEvent;
      _waiting = _waitingWithImage = _waitingForEvent = false;
      // A change event's read that completes means the clipboard answers
      // again: polling resumes even if a hung call never does.
      return _read(withImage: image).then((_) {
        if (event) _hung = 0;
      });
    }).catchError((Object _) {});
  }

  /// Drops the waiting read (a new epoch): Resume's skip, or a timeout when
  /// only ticks asked for it.
  void _dropWaiting() {
    _epoch++;
    _waiting = _waitingWithImage = _waitingForEvent = false;
  }

  /// [f] within its timeout; a timeout ends the read, and is logged once.
  Future<T> _within<T>(Future<T> f, String what, {bool image = false}) =>
      f.timeout(image ? imageTimeout : callTimeout, onTimeout: () {
        _hung++;
        unawaited(f.then<void>((_) {}, onError: (Object _) {}).whenComplete(() => _hung = _hung > 0 ? _hung - 1 : 0));
        if (_waiting && !_waitingForEvent) _dropWaiting();
        logLine('[capture] clipboard read timed out ($what)');
        throw TimeoutException(what);
      });

  Future<String?> _text() => _within(_ch.readText(foreign: true), 'text');
  Future<bool> _sensitive() => _within(_ch.hasTarget(sensitiveTarget, foreign: true), 'targets');
  Future<bool> _owned() => _within(_ch.isOwnedByUs(), 'owner');

  Future<void> _read({required bool withImage}) async {
    if (_clips.isClosed || _isPaused()) return;
    if (await _owned()) return;
    if (_skipSensitive() && await _sensitive()) {
      // Remember it as seen, so it isn't captured if the setting flips later.
      _lastText = await _text() ?? _lastText;
      return;
    }
    final text = await _text();
    // A password manager's copy may have landed between the check and the
    // read: check again before keeping anything (final review, Important 6).
    if (_skipSensitive() && await _sensitive()) {
      _lastText = text ?? _lastText;
      return;
    }
    if (text != null && text.isNotEmpty && text != _lastText) {
      _lastText = text;
      if (_skipNext) {
        _skipNext = false;
      } else if (!_ignored.remove(text) && !_clips.isClosed && !_isPaused()) {
        _emit(CapturedText(text, 'text/plain'));
      }
    }
    if (!withImage) return;
    if (_hold case final h?) {
      h._pending = true; // read once, when the hold ends
      return;
    }
    // Clippy may have written since the text read (a paste): the native read
    // refuses then too, and this saves asking (plan 8 Call 2).
    if (await _owned()) return;
    final image = await _within(_ch.readImage(foreign: true), 'image', image: true);
    if (image == null) return;
    final hash = image.sha256;
    // The capture's own copy (the shot's size, up to 2 s after the portal
    // answered): seen, never a second clip.
    if (_skipShot case final s? when DateTime.now().isBefore(s.until) && (image.width, image.height) == s.size) {
      _skipShot = null;
      _lastImageHash = hash;
      s.hold._dropped = true;
      logLine('[capture] dropped the screenshot\'s own copy (${image.width}x${image.height})');
      return;
    }
    if (hash == _lastImageHash) return;
    _lastImageHash = hash;
    if (!_clips.isClosed) _emit(CapturedImage(image));
  }

  /// Capture resumed after incognito: what's on the clipboard now was copied
  /// while paused, so it's marked as seen and never kept (plan 3: v0.4.2
  /// captured it on the next poll). Nothing is read while paused.
  Future<void> skipCurrent() {
    _dropWaiting();
    return _queue = _queue.then((_) async {
      if (_clips.isClosed) return;
      try {
        final text = await _within(_ch.readText(), 'text');
        // Unreadable now: the next new text is skipped instead.
        if (text == null) {
          _skipNext = true;
        } else {
          _lastText = text;
        }
        final image = await _within(_ch.readImage(), 'image', image: true);
        if (image != null) _lastImageHash = image.sha256;
      } catch (_) {
        _skipNext = true;
      }
    });
  }

  /// Set when Resume couldn't read what was there: the next new text is
  /// taken as the one copied while paused.
  bool _skipNext = false;

  // Logged so tool/it/paste.sh can prove Clippy's own write is never read.
  void _emit(CapturedClip c) {
    logLine('[capture] emitted ${c is CapturedImage ? 'image' : 'text'}');
    _clips.add(c);
  }
}

/// A screenshot's hold on image reads (plan 6 Call 2).
class ImageHold {
  ImageHold._(this._w, Duration maxHold, this._grace) {
    _timer = Timer(maxHold, end); // a hold left open ends itself
  }
  final ClipboardWatcher _w;
  final Duration _grace;
  late final Timer _timer;
  bool _pending = false, _ended = false, _dropped = false;

  /// A copy of the shot's size was dropped: before the Response, or in the
  /// 2 s after it.
  bool get droppedShotCopy => _dropped;

  /// [shot]: the capture's size, which the portal's copy has; left out on a
  /// cancel or failure, when whatever waited is captured as usual.
  void end({(int, int)? shot}) {
    if (_ended) return;
    _ended = true;
    _timer.cancel();
    if (identical(_w._hold, this)) _w._hold = null;
    if (shot != null) _w._skipShot = (size: shot, until: DateTime.now().add(_grace), hold: this);
    if (_pending) _w._enqueue(withImage: true);
  }
}

