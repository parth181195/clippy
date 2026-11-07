import 'dart:async';
import 'dart:typed_data';

import 'package:clippy_desktop/capture/clipboard_channel.dart';
import 'package:clippy_desktop/capture/watcher.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_clipboard.dart';

Future<List<CapturedClip>> run(FakeClipboard fake, Future<void> Function(ClipboardWatcher w) act,
    {bool sensitive = true, Duration poll = const Duration(milliseconds: 10)}) async {
  final w = ClipboardWatcher(fake, isPaused: () => false, skipSensitive: () => sensitive, textPoll: poll);
  final got = <CapturedClip>[];
  final sub = w.clips.listen(got.add);
  await act(w);
  await Future<void>.delayed(const Duration(milliseconds: 60));
  await sub.cancel();
  w.dispose();
  return got;
}

final image = ImageRead(png: Uint8List.fromList([1, 2, 3]), thumb: Uint8List.fromList([4]), width: 2, height: 1, sha256: 'h1');

void main() {
  test('a change emits new text once', () async {
    final fake = FakeClipboard()..text = 'hello';
    final got = await run(fake, (_) async => fake.emitChange());
    expect(got.whereType<CapturedText>().map((c) => c.text), ['hello']);
  });

  test('sensitive copies are skipped', () async {
    final fake = FakeClipboard()
      ..text = 'secret-pw'
      ..targets = ['UTF8_STRING', 'x-kde-passwordManagerHint'];
    final got = await run(fake, (_) async => fake.emitChange());
    expect(got, isEmpty);
  });

  test('a sensitive copy stays skipped after the setting flips', () async {
    final fake = FakeClipboard()
      ..text = 'secret-pw'
      ..targets = ['UTF8_STRING', 'x-kde-passwordManagerHint'];
    var skip = true;
    final w = ClipboardWatcher(fake, isPaused: () => false, skipSensitive: () => skip,
        textPoll: const Duration(milliseconds: 10));
    final got = <CapturedClip>[];
    w.clips.listen(got.add);
    fake.emitChange();
    await Future<void>.delayed(const Duration(milliseconds: 40));
    skip = false; // remembered as seen, so the poll doesn't capture it now
    await Future<void>.delayed(const Duration(milliseconds: 40));
    w.dispose();
    expect(got, isEmpty);
  });

  // KeePassXC's copy lands between the hint check and the text read: the
  // re-check after the read must still catch it (final review, Important 6).
  test('a password copy racing the hint check is still skipped', () async {
    final fake = _RacingClipboard()
      ..text = 'secret-pw'
      ..targets = ['UTF8_STRING', 'x-kde-passwordManagerHint'];
    final got = await run(fake, (_) async => fake.emitChange());
    expect(got, isEmpty);
  });

  test('pipeline ignores changes we own', () async {
    final fake = FakeClipboard()
      ..text = 'pasted by clippy'
      ..owned = true;
    final got = await run(fake, (_) async => fake.emitChange());
    expect(got, isEmpty);
  });

  test('our own write followed by markChanged makes no clip', () async {
    final fake = FakeClipboard()
      ..text = 'pasted by clippy'
      ..targets = ['UTF8_STRING', 'image/png']
      ..image = image
      ..owned = true;
    final got = await run(fake, (w) async => w.markChanged(), poll: const Duration(hours: 1));
    expect(got, isEmpty);
    expect((fake.textReads, fake.imageReads), (0, 0));
  });

  test('images are never read on the text poll', () async {
    final fake = FakeClipboard()
      ..text = 'x'
      ..targets = ['image/png']
      ..image = image;
    await run(fake, (_) => Future<void>.delayed(const Duration(milliseconds: 120)));
    // One read at launch (what's already there); none on any poll after it.
    expect(fake.imageReads, 1);
    expect(fake.textReads, greaterThan(5));
  });

  test('an image change emits the image once', () async {
    final fake = FakeClipboard()
      ..targets = ['image/png']
      ..image = image;
    final got = await run(fake, (_) async {
      fake.emitChange();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      fake.emitChange(); // same bytes again
    });
    expect(got.whereType<CapturedImage>(), hasLength(1));
  });

  test('the watcher dedupes images by the native hash (plan 6 Call 9)', () async {
    final fake = FakeClipboard()
      ..targets = ['image/png']
      ..image = image;
    final got = await run(fake, (_) async {
      fake.emitChange();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      // Other bytes, the same native hash: the same image.
      fake.image = ImageRead(png: Uint8List.fromList([9, 9]), thumb: image.thumb, width: 2, height: 1, sha256: 'h1');
      fake.emitChange();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      // The same bytes, another hash: a new image.
      fake.image = ImageRead(png: image.png, thumb: image.thumb, width: 2, height: 1, sha256: 'h2');
      fake.emitChange();
    });
    expect(got.whereType<CapturedImage>(), hasLength(2));
  });

  test('ignoreText skips exactly that text once', () async {
    final fake = FakeClipboard()..text = '123456';
    final got = await run(fake, (w) async {
      w.ignoreText('123456');
      fake.emitChange();
    });
    expect(got, isEmpty);
  });

  test('nothing is read while paused', () async {
    final fake = FakeClipboard()..text = 'during incognito';
    final w = ClipboardWatcher(fake, isPaused: () => true, skipSensitive: () => true,
        textPoll: const Duration(milliseconds: 10));
    fake.emitChange();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    w.dispose();
    expect(fake.textReads, 0);
  });

  // v0.4.2's first poll captured what was already on the clipboard; an image
  // there at launch was never read (plan 1 deferred minor).
  test('an image already on the clipboard at start is captured once', () async {
    final fake = FakeClipboard()
      ..targets = ['image/png']
      ..image = image;
    final got = await run(fake, (_) async {
      await Future<void>.delayed(const Duration(milliseconds: 40)); // several text-only polls
    });
    expect(got.whereType<CapturedImage>(), hasLength(1));
  });
  // Plan 3: v0.4.2 captured a copy made during incognito on the first poll
  // after Resume. Resume now marks what's there as seen, without keeping it.
  test("what was copied while paused isn't captured after resume", () async {
    var paused = true;
    final fake = FakeClipboard()
      ..text = 'secret from incognito'
      ..targets = ['image/png', 'text/plain']
      ..image = image;
    final w = ClipboardWatcher(fake, isPaused: () => paused, skipSensitive: () => true,
        textPoll: const Duration(milliseconds: 10));
    final got = <CapturedClip>[];
    final sub = w.clips.listen(got.add);
    fake.emitChange();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    paused = false;
    await w.skipCurrent();
    fake.emitChange();
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(got, isEmpty);
    fake.text = 'after resume';
    await Future<void>.delayed(const Duration(milliseconds: 40));
    await sub.cancel();
    w.dispose();
    expect(got.whereType<CapturedText>().map((c) => c.text), ['after resume']);
  });
  // Plan 6 Call 2: one capture, one clip (Review Focus 1).
  group('a screenshot hold', () {
    ImageRead shot(String sha, {int w = 2560, int h = 1440}) =>
        ImageRead(png: Uint8List.fromList([7]), thumb: Uint8List.fromList([8]), width: w, height: h, sha256: sha);
    Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 30));

    test("the portal's copy before the Response is dropped when it has the shot's size", () async {
      final fake = FakeClipboard()..targets = ['image/png'];
      late ImageHold hold;
      final got = await run(fake, (w) async {
        await settle();
        final reads = fake.imageReads;
        hold = w.holdImages();
        fake.image = shot('s1');
        fake.emitChange();
        await settle();
        expect(fake.imageReads, reads); // not read while held, nor on a timer
        hold.end(shot: (2560, 1440));
        await settle();
        expect(fake.imageReads, reads + 1); // read once, at the end
      });
      expect(got.whereType<CapturedImage>(), isEmpty);
      expect(hold.droppedShotCopy, true);
    });

    test("the portal's copy up to 2 s after the Response is dropped once", () async {
      final fake = FakeClipboard()..targets = ['image/png'];
      late ImageHold hold;
      final got = await run(fake, (w) async {
        await settle();
        hold = w.holdImages()..end(shot: (2560, 1440));
        fake.image = shot('s2');
        fake.emitChange();
        await settle();
        fake.image = shot('s3'); // a third same-size copy: the person's own
        fake.emitChange();
      });
      expect(got.whereType<CapturedImage>().map((c) => c.image.sha256), ['s3']);
      expect(hold.droppedShotCopy, true);
    });

    test('a different-size image copied during the hold is captured when it ends; text at once', () async {
      final fake = FakeClipboard()..targets = ['image/png', 'UTF8_STRING'];
      final got = await run(fake, (w) async {
        await settle();
        final hold = w.holdImages();
        fake
          ..image = shot('other', w: 100, h: 50)
          ..text = 'typed meanwhile';
        fake.emitChange();
        await settle();
        hold.end(shot: (2560, 1440));
      });
      expect(got.whereType<CapturedText>().map((c) => c.text), ['typed meanwhile']);
      expect(got.whereType<CapturedImage>().map((c) => c.image.sha256), ['other']);
    });

    test('a cancel releases a held image as a normal clip; no copy means droppedShotCopy false', () async {
      final fake = FakeClipboard()..targets = ['image/png'];
      late ImageHold quiet;
      final got = await run(fake, (w) async {
        await settle();
        final hold = w.holdImages();
        fake.image = shot('s4');
        fake.emitChange();
        await settle();
        hold.end(); // cancelled
        await settle();
        quiet = w.holdImages()..end(shot: (2560, 1440)); // a portal that copied nothing
      });
      expect(got.whereType<CapturedImage>().map((c) => c.image.sha256), ['s4']);
      expect(quiet.droppedShotCopy, false);
    });

    test('a hold left open ends itself', () async {
      final fake = FakeClipboard()..targets = ['image/png'];
      final got = await run(fake, (w) async {
        await settle();
        w.holdImages(maxHold: const Duration(milliseconds: 40));
        fake.image = shot('s5');
        fake.emitChange();
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });
      expect(got.whereType<CapturedImage>().map((c) => c.image.sha256), ['s5']);
    });
  });

  // Plan 8 Call 1: a stuck owner (an INCR transfer that never ends).
  group('a stuck owner', () {
    test('a hung read leaves one read waiting: ticks pile nothing up behind it', () async {
      final hang = Completer<String?>();
      final fake = FakeClipboard()..hangText = hang;
      final w = ClipboardWatcher(fake, isPaused: () => false, skipSensitive: () => false,
          textPoll: const Duration(milliseconds: 2), callTimeout: const Duration(hours: 1));
      await Future<void>.delayed(const Duration(milliseconds: 100)); // ~50 ticks
      expect(fake.textReads, 1);
      fake.hangText = null;
      hang.complete(null);
      await Future<void>.delayed(Duration.zero); // the chain runs in microtasks
      expect(fake.textReads, lessThanOrEqualTo(2), reason: 'one waiting read, not one per tick');
      w.dispose();
    });

    test('a read that times out ends, and the next change event reads at once', () async {
      final fake = FakeClipboard()..hangText = Completer<String?>();
      final w = ClipboardWatcher(fake, isPaused: () => false, skipSensitive: () => false,
          textPoll: const Duration(hours: 1), callTimeout: const Duration(milliseconds: 20));
      final got = <CapturedClip>[];
      w.clips.listen(got.add);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      fake
        ..hangText = null // a new owner, who answers
        ..text = 'after the stuck one';
      fake.emitChange();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(got.whereType<CapturedText>().map((c) => c.text), ['after the stuck one']);
      w.dispose();
    });

    test('after a timeout, ticks wait until the hung call answers, then reading resumes', () async {
      final hang = Completer<String?>();
      final fake = FakeClipboard()..hangText = hang;
      final w = ClipboardWatcher(fake, isPaused: () => false, skipSensitive: () => false,
          textPoll: const Duration(milliseconds: 5), callTimeout: const Duration(milliseconds: 20));
      final got = <CapturedClip>[];
      w.clips.listen(got.add);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      fake
        ..hangText = null
        ..text = 'later';
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(fake.textReads, 1, reason: 'ticks are skipped while the timed-out call is out');
      hang.complete(null); // GTK gives the retrieval up
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(got.whereType<CapturedText>().map((c) => c.text), ['later']);
      w.dispose();
    });

    test('a change event while a text read waits widens it to an image read', () async {
      final hang = Completer<String?>();
      final fake = FakeClipboard()
        ..targets = ['UTF8_STRING', 'image/png']
        ..hangText = hang;
      final w = ClipboardWatcher(fake, isPaused: () => false, skipSensitive: () => false,
          textPoll: const Duration(milliseconds: 5), callTimeout: const Duration(hours: 1));
      final got = <CapturedClip>[];
      w.clips.listen(got.add);
      await Future<void>.delayed(const Duration(milliseconds: 20)); // the start read hangs; a tick waits
      fake.image = image;
      fake.emitChange();
      fake.hangText = null;
      hang.complete(null);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(got.whereType<CapturedImage>().map((c) => c.image.sha256), ['h1']);
      w.dispose();
    });
  });

  test('the image read checks ownership again: Clippy wrote after the text read → no image', () async {
    final fake = _OwnedAfterText()
      ..text = 'theirs'
      ..targets = ['UTF8_STRING', 'image/png']
      ..image = image;
    final got = await run(fake, (_) async => fake.emitChange(), poll: const Duration(hours: 1));
    expect(got.whereType<CapturedImage>(), isEmpty);
    expect(fake.imageReads, 0);
  });

  test("a read queued while paused doesn't run after resuming: Resume's skip comes first", () async {
    var paused = false;
    final fake = FakeClipboard()
      ..targets = ['UTF8_STRING', 'image/png']
      ..image = image
      ..imageDelay = const Duration(milliseconds: 60); // the start read is busy decoding
    final w = ClipboardWatcher(fake, isPaused: () => paused, skipSensitive: () => false,
        textPoll: const Duration(milliseconds: 5));
    final got = <CapturedClip>[];
    w.clips.listen(got.add);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    paused = true;
    fake.text = 'copied while paused';
    await Future<void>.delayed(const Duration(milliseconds: 25)); // ticks queue behind the decode
    paused = false;
    unawaited(w.skipCurrent());
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(got.whereType<CapturedText>(), isEmpty);
    w.dispose();
  });
}

/// Clippy pastes between the text read and the image read.
class _OwnedAfterText extends FakeClipboard {
  @override
  Future<String?> readText({bool foreign = false}) async {
    final t = await super.readText(foreign: foreign);
    owned = true;
    return t;
  }
}

/// The hint isn't there at the first check, then is (the copy changed between).
class _RacingClipboard extends FakeClipboard {
  int _checks = 0;
  @override
  Future<bool> hasTarget(String target, {bool foreign = false}) async => _checks++ > 0 && targets.contains(target);
}
