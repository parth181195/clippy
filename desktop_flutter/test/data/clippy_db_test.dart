import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

late Directory tmp;

/// A database file created by executing [sqlFile], like an older Clippy left it.
String tempDbFrom(String sqlFile) {
  final path = '${tmp.path}/old.db';
  final raw = sqlite3.open(path)..execute(File(sqlFile).readAsStringSync());
  raw.close();
  return path;
}

Set<String> columns(String path, String table) {
  final raw = sqlite3.open(path);
  try {
    return {for (final r in raw.select('PRAGMA table_info($table)')) r['name'] as String};
  } finally {
    raw.close();
  }
}

Set<String> tables(String path) {
  final raw = sqlite3.open(path);
  try {
    return {for (final r in raw.select("SELECT name FROM sqlite_master WHERE type = 'table'")) r['name'] as String};
  } finally {
    raw.close();
  }
}

Uint8List bytes(String s) => Uint8List.fromList(utf8.encode(s));

void main() {
  setUp(() => tmp = Directory.systemTemp.createTempSync('clippy-db-'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('opens a 0.3.1 database and applies v0.4.2 migrations', () {
    final path = tempDbFrom('test/fixtures/schema_v031.sql');
    final db = ClippyDb.open(path);
    expect(columns(path, 'clips'), containsAll(['source_device_id', 'source_device_name']));
    expect(columns(path, 'paired_devices'), containsAll(['last_seen', 'device_os', 'app_version']));
    expect(tables(path), contains('otp_codes'));
    expect(db.excludedApps(), containsAll(['keepassxc', 'bitwarden', '1password', 'gnome-keyring']));
    expect(db.excludedApps(), containsAll(['io.ente.auth', 'ente_auth', 'com.belmoussaoui.Authenticator']));
    db.close();
  });

  test('opening twice is idempotent', () {
    final path = '${tmp.path}/nested/dir/clippy.db';
    ClippyDb.open(path).close();
    final before = columns(path, 'paired_devices');
    ClippyDb.open(path).close();
    expect(columns(path, 'paired_devices'), before);
  });

  test('insertClip dedupes by sha256 of content', () {
    final db = ClippyDb.open('${tmp.path}/c.db');
    final a = db.insertClip(type: ContentType.text, content: bytes('hi'), mime: 'text/plain', preview: 'hi', nowMs: 1);
    final b = db.insertClip(type: ContentType.text, content: bytes('hi'), mime: 'text/plain', preview: 'hi', nowMs: 2);
    expect(a.wasNew, isTrue);
    expect(b, (id: a.id, wasNew: false));
    db.close();
  });

  test('insertClip stores a given contentHash and dedupes on it (plan 6 Call 9)', () {
    final db = ClippyDb.open('${tmp.path}/h.db');
    final a = db.insertClip(type: ContentType.image, content: bytes('x'), mime: 'image/png', preview: 'i', nowMs: 1, contentHash: 'h');
    final b = db.insertClip(type: ContentType.image, content: bytes('y'), mime: 'image/png', preview: 'i', nowMs: 2, contentHash: 'h');
    expect((a.wasNew, b.wasNew, b.id), (true, false, a.id));
    db.close();
  });

  test('prune keeps favourites', () {
    final path = '${tmp.path}/p.db';
    final db = ClippyDb.open(path);
    final ids = [
      for (var i = 0; i < 5; i++)
        db.insertClip(type: ContentType.text, content: bytes('c$i'), mime: 'text/plain', preview: 'c$i', nowMs: i).id,
    ];
    final raw = sqlite3.open(path)..execute('UPDATE clips SET is_favorite = 1 WHERE id = ?', [ids.first]);
    raw.close();
    expect(db.prune(2), 3);
    // v0.4.2 deletes (total - limit) of the oldest non-favourites, so a kept
    // favourite still counts toward the limit: c1, c2, c3 go.
    expect(db.listClips().map((c) => c.preview), unorderedEquals(['c0', 'c4']));
    db.close();
  });

  test('pins do not protect from pruning (v0.4.2 P02-15)', () {
    final path = '${tmp.path}/pin.db';
    final db = ClippyDb.open(path);
    final ids = [
      for (var i = 0; i < 3; i++)
        db.insertClip(type: ContentType.text, content: bytes('p$i'), mime: 'text/plain', preview: 'p$i', nowMs: i).id,
    ];
    final raw = sqlite3.open(path)..execute('UPDATE clips SET is_pinned = 1 WHERE id = ?', [ids.first]);
    raw.close();
    expect(db.prune(2), 1);
    expect(db.listClips().map((c) => c.preview), unorderedEquals(['p1', 'p2']));
    db.close();
  });

  test('listClips orders pinned, then favourites, then newest', () {
    final path = '${tmp.path}/o.db';
    final db = ClippyDb.open(path);
    for (var i = 0; i < 4; i++) {
      db.insertClip(type: ContentType.text, content: bytes('o$i'), mime: 'text/plain', preview: 'o$i', nowMs: i);
    }
    final raw = sqlite3.open(path)
      ..execute("UPDATE clips SET is_pinned = 1 WHERE preview = 'o0'")
      ..execute("UPDATE clips SET is_favorite = 1 WHERE preview = 'o1'");
    raw.close();
    expect(db.listClips().map((c) => c.preview), ['o0', 'o1', 'o3', 'o2']);
    db.close();
  });

  test('newestClipId ignores pins and favourites (paste last, P04-07)', () {
    final path = '${tmp.path}/n.db';
    final db = ClippyDb.open(path);
    expect(db.newestClipId(), isNull);
    final old = db.insertClip(type: ContentType.text, content: bytes('old'), mime: 'text/plain', preview: 'old', nowMs: 1);
    final fresh = db.insertClip(type: ContentType.text, content: bytes('new'), mime: 'text/plain', preview: 'new', nowMs: 2);
    final raw = sqlite3.open(path)..execute('UPDATE clips SET is_pinned = 1 WHERE id = ?', [old.id]);
    raw.close();
    expect(db.newestClipId(), fresh.id);
    db.close();
  });

  test('thumbnailSizes reads each PNG header without loading the image', () {
    final db = ClippyDb.open('${tmp.path}/s.db');
    final id = db.insertClip(type: ContentType.image, content: bytes('x'), mime: 'image/png', preview: 'Image', nowMs: 1).id;
    // A PNG signature and IHDR claiming 2560×1440; nothing else is read.
    final header = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82,
        0, 0, 10, 0, 0, 0, 5, 160]);
    db.setThumbnail(id, header);
    expect(db.thumbnailSizes(), [(id: id, width: 2560, height: 1440)]);
    db.close();
  });

  test('thumbnails and content round-trip', () {
    final db = ClippyDb.open('${tmp.path}/t.db');
    final png = Uint8List.fromList([137, 80, 78, 71]);
    final id = db.insertClip(type: ContentType.image, content: png, mime: 'image/png', preview: 'Image 1×1', nowMs: 1).id;
    db.setThumbnail(id, png);
    expect(db.thumbnailFor(id), png);
    expect(db.contentFor(id)?.mime, 'image/png');
    expect(db.listClips().single.hasThumbnail, isTrue);
    db.close();
  });
}
