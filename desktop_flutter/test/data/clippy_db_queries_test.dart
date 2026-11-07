import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:sqlite3/sqlite3.dart';

Uint8List png(int w, int h) => Uint8List.fromList(img.encodePng(img.Image(width: w, height: h)));
String hex(List<int> b) => [for (final x in b) x.toRadixString(16).padLeft(2, '0')].join();

void main() {
  late Directory tmp;
  late ClippyDb db;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-queries-');
    db = ClippyDb.open('${tmp.path}/c.db');
  });
  tearDown(() {
    db.close();
    tmp.deleteSync(recursive: true);
  });

  /// Writes as another program (Electron) would: a second connection.
  void raw(String sql) {
    final r = sqlite3.open('${tmp.path}/c.db');
    try {
      r.execute(sql);
    } finally {
      r.close();
    }
  }

  int add(String s, int at, {ContentType type = ContentType.text, String mime = 'text/plain'}) => db
      .insertClip(type: type, content: utf8.encode(s), mime: mime, preview: s.length > 280 ? s.substring(0, 280) : s,
          nowMs: at)
      .id;
  List<String> previews(ClipQuery q) => [for (final c in db.queryClips(q)) c.preview];

  test('queryClips orders pinned, then favourites, then newest', () {
    add('old', 1);
    final fav = add('fav', 2);
    final pin = add('pin', 3);
    add('new', 4);
    db.toggleFavorite(fav);
    db.togglePin(pin);
    expect(previews(const ClipQuery()), ['pin', 'fav', 'new', 'old']);
  });

  test('queryClips caps at 500 (P02-01)', () {
    for (var i = 0; i < 510; i++) {
      add('clip $i', i);
    }
    expect(db.queryClips(const ClipQuery()), hasLength(500));
  });

  test('search is a prefix match over the preview (P02-02)', () {
    add('react three fiber', 1);
    add('${'x' * 290} hidden-word', 2);
    expect(previews(const ClipQuery(text: 'reac')), ['react three fiber']);
    expect(previews(const ClipQuery(text: 'hidden')), isEmpty); // past the 280-character preview
  });

  test('search, type and favourites combine (P02-03)', () {
    final a = add('https://react.dev', 1, type: ContentType.link);
    add('react notes', 2);
    add('https://react.dev/learn', 3, type: ContentType.link);
    db.toggleFavorite(a);
    expect(previews(const ClipQuery(text: 'react', type: ContentType.link)), ['https://react.dev', 'https://react.dev/learn']);
    expect(previews(const ClipQuery(text: 'react', type: ContentType.link, favouritesOnly: true)), ['https://react.dev']);
  });

  test('search, type and date combine; counts follow the type and date (plan 8 Call 4)', () {
    final now = DateTime(2026, 11, 7, 12);
    final today = DateTime(2026, 11, 7, 9).millisecondsSinceEpoch;
    final yesterday = DateTime(2026, 11, 6, 22).millisecondsSinceEpoch;
    final older = DateTime(2026, 10, 1).millisecondsSinceEpoch;
    add('https://react.dev', today, type: ContentType.link);
    add('react notes', today);
    add('https://react.dev/learn', yesterday, type: ContentType.link);
    add('https://reactjs.org', older, type: ContentType.link);
    expect(previews(ClipQuery(text: 'react', type: ContentType.link, date: DateToken.today, now: now)),
        ['https://react.dev']);
    expect(previews(ClipQuery(text: 'react', type: ContentType.link, date: DateToken.yesterday, now: now)),
        ['https://react.dev/learn']);
    expect(previews(ClipQuery(type: ContentType.link, date: DateToken.month, now: now)),
        ['https://react.dev', 'https://react.dev/learn']);
    expect(db.countClips(ClipQuery(type: ContentType.link, date: DateToken.week, now: now)), 2);
    expect(db.countClips(ClipQuery(date: DateToken.today, now: now)), 2);
  });

  test('FTS syntax never throws (Review Focus 1)', () {
    add('say "hi" (now)', 1);
    for (final q in ['"', 'a"b', 'NEAR(', '-x', 'a:b', '^', '*', '(', ')', 'AND', 'OR', 'NOT', 'say "']) {
      expect(() => db.queryClips(ClipQuery(text: q)), returnsNormally, reason: q);
    }
    expect(previews(const ClipQuery(text: 'say "')), ['say "hi" (now)']);
  });

  // Final review I4 / the M2a memory gate: the list never reads a blob. The
  // aspect comes from the preview the Flutter pipeline writes ("Image W×H"),
  // else from thumbnail sizes learnt once (the start-up backfill reads them).
  test('summaries carry the mime and size, and the image size from its preview', () {
    final id = db.insertClip(type: ContentType.image, content: png(1280, 400), mime: 'image/png', preview: 'Image 1280×400',
        nowMs: 1).id;
    db.setThumbnail(id, png(320, 100));
    final c = db.queryClips(const ClipQuery()).single;
    expect((c.mime, c.byteSize > 0, c.thumbWidth, c.thumbHeight, c.hasThumbnail), ('image/png', true, 1280, 400, true));
  });

  test("an Electron image's aspect is learnt from its thumbnail once, not on every query", () {
    final id = db.insertClip(type: ContentType.image, content: png(1080, 2400), mime: 'image/png',
        preview: 'Image 51234 bytes', nowMs: 1).id;
    raw("INSERT INTO clip_thumbnails(clip_id, png_bytes) VALUES ($id, x'00')"); // as Electron left it
    expect(db.queryClips(const ClipQuery()).single.thumbWidth, isNull);
    db.setThumbnail(id, png(144, 320)); // the backfill re-cuts it; its size is now known
    expect((db.queryClips(const ClipQuery()).single.thumbWidth, db.queryClips(const ClipQuery()).single.thumbHeight),
        (144, 320));
  });

  test('thumbnailSizes teaches the list the sizes it read', () {
    final id = db.insertClip(type: ContentType.image, content: png(4, 2), mime: 'image/png', preview: 'Image 9 bytes', nowMs: 1).id;
    raw("INSERT INTO clip_thumbnails(clip_id, png_bytes) VALUES ($id, x'${hex(png(200, 100))}')");
    expect(db.queryClips(const ClipQuery()).single.thumbWidth, isNull);
    db.thumbnailSizes();
    expect(db.queryClips(const ClipQuery()).single.thumbWidth, 200);
  });

  test('counts give the total, favourites and each type', () {
    add('a', 1);
    final b = add('https://b.dev', 2, type: ContentType.link);
    db.toggleFavorite(b);
    final n = db.counts();
    expect((n.total, n.favourites, n.byType[ContentType.link], n.byType[ContentType.text], n.byType[ContentType.file]),
        (2, 1, 1, 1, 0));
  });

  test('toggles return the new state', () {
    final id = add('a', 1);
    expect(db.toggleFavorite(id), isTrue);
    expect(db.toggleFavorite(id), isFalse);
    expect(db.togglePin(id), isTrue);
  });

  test('delete refuses pinned and favourite clips unless forced (P02-16)', () {
    final pin = add('pin', 1);
    final fav = add('fav', 2);
    final plain = add('plain', 3);
    db.togglePin(pin);
    db.toggleFavorite(fav);
    expect(db.deleteClip(pin), isFalse);
    expect(db.deleteClip(fav), isFalse);
    expect(db.deleteClip(plain), isTrue);
    expect(db.deleteClip(pin, force: true), isTrue);
    expect(previews(const ClipQuery()), ['fav']);
  });

  test('deleteMany keeps pinned and favourites and counts them (P04-14)', () {
    final ids = [add('a', 1), add('b', 2), add('c', 3)];
    db.togglePin(ids[0]);
    expect(db.deleteMany(ids), (deleted: 2, kept: 1));
    expect(previews(const ClipQuery()), ['a']);
  });

  test('saveEdited makes a new clip with the same type and mime, source "Clippy (edited)", and dedupes (P05-04, P05-08)',
      () {
    final orig = add('https://a.dev', 1, type: ContentType.link);
    final r = db.saveEdited(orig, 'https://a.dev/edited', nowMs: 5);
    expect(r.wasNew, isTrue);
    final c = db.queryClips(const ClipQuery()).first;
    expect((c.id, c.type, c.mime, c.sourceApp, c.preview),
        (r.id, ContentType.link, 'text/plain', 'Clippy (edited)', 'https://a.dev/edited'));
    expect(db.saveEdited(orig, 'https://a.dev', nowMs: 6), (id: orig, wasNew: false));
    expect(db.queryClips(const ClipQuery()), hasLength(2)); // the original stays
  });

  test('merge joins text clips in list order with newlines, detects the type, source "Clippy (merged)" (P04-13)', () {
    final a = add('first', 1);
    final b = add('second', 2);
    final r = db.merge([b, a], nowMs: 9)!;
    final c = db.queryClips(const ClipQuery()).first;
    expect((c.id, c.preview, c.sourceApp, c.type), (r.id, 'second\nfirst', 'Clippy (merged)', ContentType.text));
    expect(db.queryClips(const ClipQuery()), hasLength(3)); // the originals stay
  });

  test('merge skips images and files, and needs two text clips', () {
    final t = add('only text', 1);
    final i = db.insertClip(type: ContentType.image, content: png(2, 2), mime: 'image/png', preview: 'Image', nowMs: 2).id;
    final f = add('bytes', 3, type: ContentType.file, mime: 'application/pdf');
    expect(db.merge([t, i, f], nowMs: 9), isNull);
  });

  test("pasting an older clip doesn't reorder history (P04-16)", () {
    add('old', 1);
    add('new', 2);
    add('old', 3); // the same content again: no new row, no new time
    expect(previews(const ClipQuery()), ['new', 'old']);
  });

  test('actionsFor(link) returns the seeded "Open in browser" (PX-32)', () {
    final a = db.actionsFor(ContentType.link).single;
    expect((a.label, a.kind, a.command), ('Open in browser', 'open_url', null));
    expect(a.args, isEmpty);
    expect(db.actionsFor(ContentType.emoji), isEmpty);
  });

  test("imageSize uses the preview's size, else reads the content once and remembers it", () {
    final a = db.insertClip(type: ContentType.image, content: png(8, 8), mime: 'image/png', preview: 'Image 1280×400', nowMs: 1).id;
    expect(db.imageSize(a), (width: 1280, height: 400));
    final b = db.insertClip(type: ContentType.image, content: png(1080, 2400), mime: 'image/png',
        preview: 'Image 999 bytes', nowMs: 2).id;
    expect(db.imageSize(b), (width: 1080, height: 2400));
    raw("UPDATE clips SET content = x'00' WHERE id = $b"); // not read again
    expect(db.imageSize(b), (width: 1080, height: 2400));
  });

  test('imageSize reads the content PNG header', () {
    final id = db.insertClip(type: ContentType.image, content: png(1080, 2400), mime: 'image/png', preview: 'Image',
        nowMs: 1).id;
    expect(db.imageSize(id), (width: 1080, height: 2400));
    expect(db.imageSize(add('text', 2)), isNull);
  });

  // Final review I4: paste all and merge read text clips only, never an image.
  test('textOf gives a text clip\'s text and nothing for an image', () {
    final t = add('words', 1);
    final i = db.insertClip(type: ContentType.image, content: png(4, 4), mime: 'image/png', preview: 'Image 4×4', nowMs: 2).id;
    expect((db.textOf(t), db.textOf(i)), ('words', null));
  });

  test('clearHistory deletes all but pinned and favourites, and says how many (P02-19)', () {
    final a = add('a', 1), b = add('b', 2);
    add('c', 3);
    add('d', 4);
    db.togglePin(a);
    db.toggleFavorite(b);
    expect(db.clearableCount(), 2);
    expect(db.clearHistory(), 2);
    expect(previews(const ClipQuery())..sort(), ['a', 'b']);
    expect(db.clearableCount(), 0);
  });

  test("deleteAction removes a custom action and refuses the type's built-in one (PX-14)", () {
    final builtIn = db.actionsFor(ContentType.link).firstWhere((a) => a.isDefault || a.kind == 'open_url');
    expect(db.deleteAction(builtIn.id), false);
    expect(db.actionsFor(ContentType.link).map((a) => a.id), contains(builtIn.id));
    final mine = db.insertAction(type: ContentType.text, label: 'Upper', command: 'tr', args: ['a-z', 'A-Z']);
    expect(db.deleteAction(mine), true);
    expect(db.actionsFor(ContentType.text), isEmpty);
    expect(db.deleteAction(mine), false);
  });

  // Final review: a long selected text was read whole on every rebuild.
  test("textLength counts a clip's characters once and remembers them", () {
    final id = add('🫠' * 300 + 'x', 1);
    expect(db.textLength(id), 301);
    raw("UPDATE clips SET content = X'61' WHERE id = $id"); // content never changes; a stale cache would show
    expect(db.textLength(id), 301);
  });
}
