import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:clippy_desktop/capture/clipboard_channel.dart';
import 'package:clippy_desktop/capture/pipeline.dart';
import 'package:clippy_desktop/capture/watcher.dart';
import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  late ClippyDb db;
  final added = <(int, ContentType)>[];
  String? focused;

  CapturePipeline pipeline({List<String> excluded = const [], int history = 500}) => CapturePipeline(
        db: db,
        excludedApps: () => excluded,
        historySize: () => history,
        focusedApp: () => focused,
        onNewClip: (id, type) => added.add((id, type)),
        nowMs: () => 1000 + added.length,
      );

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-pipe-');
    db = ClippyDb.open('${tmp.path}/c.db');
    added.clear();
    focused = null;
  });
  tearDown(() {
    db.close();
    tmp.deleteSync(recursive: true);
  });

  test('excluded app copies are skipped', () {
    focused = 'KeePassXC';
    pipeline(excluded: ['keepassxc']).handle(const CapturedText('pw', 'text/plain'));
    expect(db.listClips(), isEmpty);
    expect(added, isEmpty);
  });

  test('text is typed, attributed and announced', () {
    focused = 'kitty';
    pipeline().handle(const CapturedText('ls -la', 'text/plain'));
    final c = db.listClips().single;
    expect((c.type, c.sourceApp, c.preview), (ContentType.code, 'kitty', 'ls -la'));
    expect(added.single.$2, ContentType.code);
  });

  test('long text keeps full content, 280-char preview', () {
    final big = 'x' * (5 * 1024 * 1024);
    pipeline().handle(CapturedText(big, 'text/plain'));
    final c = db.listClips().single;
    expect(c.preview.length, 280);
    expect(utf8.decode(db.contentFor(c.id)!.content).length, big.length);
  });

  test('image stores full png and the native thumbnail', () {
    final png = Uint8List.fromList(List.generate(64, (i) => i));
    final thumb = Uint8List.fromList([9, 9, 9]);
    pipeline().handle(CapturedImage(ImageRead(png: png, thumb: thumb, width: 2560, height: 1440, sha256: 'native-hash')));
    final c = db.listClips().single;
    expect((c.type, c.preview, c.hasThumbnail), (ContentType.image, 'Image 2560×1440', true));
    expect(db.contentFor(c.id)!.content, png);
    expect(db.thumbnailFor(c.id), thumb);
    // The native hash is stored as is: the same image read again dedupes.
    pipeline().handle(CapturedImage(ImageRead(png: Uint8List(3), thumb: thumb, width: 2560, height: 1440, sha256: 'native-hash')));
    expect(db.listClips(), hasLength(1));
  });

  test('storeOwnImage: stored from screenshot, announced, deduped, and pruned to the history size (plan 6)', () {
    final p = pipeline(history: 2);
    for (var i = 0; i < 3; i++) {
      final id = p.storeOwnImage(
          png: Uint8List.fromList([i]), thumb: Uint8List.fromList([9]), width: 4, height: 3, sourceApp: 'screenshot');
      expect(id, isNotNull);
    }
    expect(p.storeOwnImage(png: Uint8List.fromList([2]), thumb: Uint8List(1), width: 4, height: 3, sourceApp: 'screenshot'), isNull);
    final clips = db.listClips();
    expect((clips.length, clips.first.sourceApp, clips.first.preview, added.length), (2, 'screenshot', 'Image 4×3', 3));
  });

  test('a re-copy is not new and not announced', () {
    final p = pipeline();
    p.handle(const CapturedText('same', 'text/plain'));
    p.handle(const CapturedText('same', 'text/plain'));
    expect(db.listClips(), hasLength(1));
    expect(added, hasLength(1));
  });

  test('a failed insert skips that copy and capture keeps running (P01-20)', () {
    final p = pipeline();
    db.close(); // every insert now throws
    expect(() => p.handle(const CapturedText('lost', 'text/plain')), returnsNormally);
    expect(added, isEmpty);
    db = ClippyDb.open('${tmp.path}/c.db'); // for tearDown
  });

  test('history is pruned after each new clip', () {
    final p = pipeline(history: 3);
    for (var i = 0; i < 5; i++) {
      p.handle(CapturedText('t$i', 'text/plain'));
    }
    expect(db.listClips().map((c) => c.preview), ['t4', 't3', 't2']);
  });
}
