import 'dart:async';

import 'package:crypto/crypto.dart';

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
class ClipboardWatcher {
  ClipboardWatcher(
    this._ch, {
    required bool Function() isPaused,
    required bool Function() skipSensitive,
    Duration textPoll = const Duration(milliseconds: 300),
  })  : _isPaused = isPaused,
        _skipSensitive = skipSensitive {
    _sub = _ch.changes.listen((c) {
      if (!c.ownedByUs) _enqueue(withImage: c.targets.any((t) => t.startsWith('image/')));
    });
    _poll = Timer.periodic(textPoll, (_) => _enqueue(withImage: false));
    // What's on the clipboard at launch, image included (v0.4.2's first poll).
    _enqueue(withImage: true);
  }

  final ClipboardChannel _ch;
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

  void dispose() {
    _poll.cancel();
    _sub.cancel();
    _clips.close();
  }

  // Reads run one at a time, in order.
  void _enqueue({required bool withImage}) {
    _queue = _queue.then((_) => _read(withImage: withImage)).catchError((Object _) {});
  }

  Future<void> _read({required bool withImage}) async {
    if (_clips.isClosed || _isPaused()) return;
    if (await _ch.isOwnedByUs()) return;
    if (_skipSensitive() && await _ch.hasTarget(sensitiveTarget)) {
      // Remember it as seen, so it isn't captured if the setting flips later.
      _lastText = await _ch.readText() ?? _lastText;
      return;
    }
    final text = await _ch.readText();
    // A password manager's copy may have landed between the check and the
    // read: check again before keeping anything (final review, Important 6).
    if (_skipSensitive() && await _ch.hasTarget(sensitiveTarget)) {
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
    final image = await _ch.readImage();
    if (image == null) return;
    final hash = sha256.convert(image.png).toString();
    if (hash == _lastImageHash) return;
    _lastImageHash = hash;
    if (!_clips.isClosed) _emit(CapturedImage(image));
  }

  /// Capture resumed after incognito: what's on the clipboard now was copied
  /// while paused, so it's marked as seen and never kept (plan 3: v0.4.2
  /// captured it on the next poll). Nothing is read while paused.
  Future<void> skipCurrent() => _queue = _queue.then((_) async {
        if (_clips.isClosed) return;
        try {
          final text = await _ch.readText();
          // Unreadable now: the next new text is skipped instead.
          if (text == null) {
            _skipNext = true;
          } else {
            _lastText = text;
          }
          final image = await _ch.readImage();
          if (image != null) _lastImageHash = sha256.convert(image.png).toString();
        } catch (_) {
          _skipNext = true;
        }
      });

  /// Set when Resume couldn't read what was there: the next new text is
  /// taken as the one copied while paused.
  bool _skipNext = false;

  // Logged so tool/it/paste.sh can prove Clippy's own write is never read.
  void _emit(CapturedClip c) {
    logLine('[capture] emitted ${c is CapturedImage ? 'image' : 'text'}');
    _clips.add(c);
  }
}
