import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/sync/syncable.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  late ClippyDb db;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-syncable-');
    db = ClippyDb.open('${tmp.path}/c.db');
  });
  tearDown(() {
    db.close();
    tmp.deleteSync(recursive: true);
  });

  var t = 1000;
  int add(String text, {ContentType type = ContentType.text, String? preview}) => db
      .insertClip(
          type: type,
          content: Uint8List.fromList(utf8.encode(text)),
          mime: type == ContentType.image ? 'image/png' : 'text/plain',
          preview: preview ?? (text.length > 280 ? text.substring(0, 280) : text),
          nowMs: t += 1000)
      .id;

  test('the backfill: the 50 newest eligible, oldest first; secrets skipped and their places filled', () {
    final early = [for (var i = 0; i < 5; i++) add('early $i')];
    final mid = [for (var i = 0; i < 46; i++) add('mid $i')];
    add('ghp_${'aB3dE5fG7hJ9kL1mN2pQ4rS6tU8vW0xY2zA4'}');
    add('eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dozjgNryP4J3jVmNHl0w5N_XgL0n3I9PlFUP0THsR8U');
    add('-----BEGIN OPENSSH PRIVATE KEY-----\nb3BlbnNzaC1rZXktdjEAAAAABG5vbmU=\n-----END OPENSSH PRIVATE KEY-----');
    add('PNG', type: ContentType.image, preview: 'Image 10×10');
    add('x' * 4097);
    add('😀' * 2000, type: ContentType.emoji); // 2000 characters, 8000 bytes
    final link = add('https://example.com/a', type: ContentType.link);
    final ids = backfillIds(db);
    expect(ids.length, 50);
    expect(ids, [...early.sublist(2), ...mid, link]); // oldest first; the two oldest drop off
    expect(backfillIds(db, sinceMs: db.summaryOf(mid.last)!.createdAt), [link]);
  });

  test('syncable: masked clips never, revealed or not; links, colours and emoji do', () {
    ClipSummary s(int id) => db.summaryOf(id)!;
    expect(syncable(s(add('ghp_${'aB3dE5fG7hJ9kL1mN2pQ4rS6tU8vW0xY2zA4'}'))), false);
    expect(syncable(s(add('hello'))), true);
    expect(syncable(s(add('https://x.dev', type: ContentType.link))), true);
    expect(syncable(s(add('#E95678', type: ContentType.color))), true);
    expect(syncable(s(add('🎉', type: ContentType.emoji))), true);
    expect(syncable(s(add('PNG', type: ContentType.image, preview: 'Image 1×1'))), false);
  });

  test('a private key past the preview never syncs, though the panel shows the preview (M5 review M7)', () {
    ClipSummary s(int id) => db.summaryOf(id)!;
    final notes = '${'notes ' * 60}\n-----BEGIN OPENSSH PRIVATE KEY-----\nb3BlbnNzaC1rZXk\n-----END OPENSSH PRIVATE KEY-----\n';
    final key = add(notes), plain = add('${'notes ' * 60} and nothing else');
    expect((syncable(s(key)), syncableIn(db, s(key)), syncableIn(db, s(plain))), (true, false, true));
    expect(backfillIds(db), isNot(contains(key)));
    expect(backfillIds(db), contains(plain));
  });

  test('no file under lib/sync/ imports lib/codes/ (plan 5 Global Constraints)', () {
    for (final f in Directory('lib/sync').listSync(recursive: true).whereType<File>()) {
      expect(f.readAsStringSync(), isNot(contains('/codes/')), reason: f.path);
    }
  });
}
