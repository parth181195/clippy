import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/paste/paste_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../capture/fake_clipboard.dart';

class RecordingClipboard extends FakeClipboard {
  final writes = <Object>[];
  @override
  Future<void> writeText(String text) async => writes.add(text);
  @override
  Future<void> writeImage(Uint8List png) async => writes.add(png);
}

void main() {
  late Directory tmp;
  late ClippyDb db;
  late RecordingClipboard clipboard;
  final events = <String>[];

  PasteService service({bool chordWorks = true, String? focused}) => PasteService(
        db: db,
        clipboard: clipboard,
        hidePanel: () async => events.add('hide'),
        focusedApp: () => focused,
        pasteChord: (shift) async {
          events.add('chord $shift');
          return chordWorks;
        },
        run: (cmd, args) async {
          events.add('$cmd ${args.join(' ')}');
          return false;
        },
        sleep: (_) async {},
      );

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-paste-');
    db = ClippyDb.open('${tmp.path}/c.db');
    clipboard = RecordingClipboard();
    events.clear();
  });
  tearDown(() {
    db.close();
    tmp.deleteSync(recursive: true);
  });

  int text(String s, int at) =>
      db.insertClip(type: ContentType.text, content: utf8.encode(s), mime: 'text/plain', preview: s, nowMs: at).id;

  test('terminals force the shifted chord', () {
    expect(isTerminalApp('com.mitchellh.ghostty'), isTrue);
    expect(isTerminalApp('user@host: ~ — Terminal'), isTrue);
    expect(isTerminalApp('org.gnome.Console'), isTrue);
    expect(isTerminalApp('firefox'), isFalse);
    expect(isTerminalApp(null), isFalse);
  });

  test('pasting hides the panel, writes the clip, then presses the chord', () async {
    final id = text('hello', 1);
    await service().pasteClip(id);
    expect(clipboard.writes, ['hello']);
    expect(events, ['hide', 'chord false']);
  });

  test('a terminal gets Ctrl+Shift+V', () async {
    await service(focused: 'kitty').pasteClip(text('ls', 1));
    expect(events.last, 'chord true');
  });

  test('images go on the clipboard as their PNG bytes', () async {
    final png = Uint8List.fromList([137, 80, 78, 71, 1, 2]);
    final id = db.insertClip(type: ContentType.image, content: png, mime: 'image/png', preview: 'Image 1×1', nowMs: 1).id;
    await service().pasteClip(id);
    expect(clipboard.writes.single, png);
  });

  test('file clips paste as their bytes decoded as UTF-8 text (v0.4.2 P04-06)', () async {
    final id = db
        .insertClip(type: ContentType.file, content: Uint8List.fromList([104, 105, 0xff]), mime: 'application/pdf',
            preview: 'f.pdf', nowMs: 1)
        .id;
    await service().pasteClip(id);
    expect(clipboard.writes, ['hi\uFFFD']);
  });

  test('paste falls back to wtype, then xdotool, then ydotool', () async {
    await service(chordWorks: false).pasteClip(text('x', 1));
    expect(events, [
      'hide',
      'chord false',
      'wtype -M ctrl v -m ctrl',
      'xdotool key --clearmodifiers ctrl+v',
      'ydotool key 29:1 47:1 47:0 29:0',
    ]);
    events.clear();
    await service(chordWorks: false, focused: 'kitty').pasteClip(text('y', 2));
    expect(events.skip(2), [
      'wtype -M ctrl -M shift v -m shift -m ctrl',
      'xdotool key --clearmodifiers ctrl+shift+v',
      'ydotool key 29:1 42:1 47:1 47:0 42:0 29:0',
    ]);
  });

  test('paste last pastes the newest clip by capture time', () async {
    text('older', 1);
    final newest = text('newest', 2);
    expect(newest, isPositive);
    await service().pasteLast();
    expect(clipboard.writes, ['newest']);
  });

  // Plan 1 minor: Enter → chord took ~620 ms against Electron's ~320. The
  // write runs during the wait for focus to return, so a slow write (it took
  // ~115 ms in the isolated session) can't push the chord out.
  test('the clipboard write starts before the wait for focus, not after it', () async {
    var clock = 0;
    int? writeStartedAt, chordAt;
    final c = _ClockedClipboard(() => writeStartedAt ??= clock);
    final s = PasteService(
      db: db,
      clipboard: c,
      hidePanel: () async {},
      focusedApp: () => null,
      pasteChord: (_) async {
        chordAt = clock;
        return true;
      },
      sleep: (d) async => clock += d.inMilliseconds,
    );
    await s.pasteClip(text('x', 1));
    expect(writeStartedAt, lessThan(50));
    expect(chordAt, lessThanOrEqualTo(320));
  });

  test('shiftedChord forces Ctrl+Shift+V', () async {
    await service().pasteClip(text('x', 1), mode: PasteMode.shiftedChord);
    expect(events.last, 'chord true');
  });

  // Call 16: an image has no plain-text form; nothing is written or pressed.
  test('plainText pastes text only, never an image', () async {
    await service().pasteClip(text('words', 1), mode: PasteMode.plainText);
    expect(clipboard.writes, ['words']);
    final img = db.insertClip(type: ContentType.image, content: Uint8List.fromList([1, 2]), mime: 'image/png',
        preview: 'Image', nowMs: 2).id;
    events.clear();
    await service().pasteClip(img, mode: PasteMode.plainText);
    expect(clipboard.writes, ['words']);
    expect(events, isEmpty);
  });

  // Call 14: Ctrl+Enter puts the clip on the clipboard; the panel stays open.
  test('copyOnly writes the clip and presses nothing', () async {
    await service().copyOnly(text('kept', 1));
    expect(clipboard.writes, ['kept']);
    expect(events, isEmpty); // no hide, no chord
  });

  // P04-12: Paste all writes the joined text once and presses one chord.
  test('pasteText hides, writes the text and presses the chord', () async {
    await service().pasteText('a\nb');
    expect(clipboard.writes, ['a\nb']);
    expect(events, ['hide', 'chord false']);
  });
}

class _ClockedClipboard extends FakeClipboard {
  _ClockedClipboard(this.onWrite);
  final void Function() onWrite;
  @override
  Future<void> writeText(String text) async => onWrite();
}
