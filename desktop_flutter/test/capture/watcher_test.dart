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
}

/// The hint isn't there at the first check, then is (the copy changed between).
class _RacingClipboard extends FakeClipboard {
  int _checks = 0;
  @override
  Future<bool> hasTarget(String target) async => _checks++ > 0 && targets.contains(target);

}
