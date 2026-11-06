import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/links/previews.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  late ClippyDb db;
  late List<String> fetched;
  late List<int> updated;
  var on = true;
  var at = 0;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-previews-');
    db = ClippyDb.open('${tmp.path}/c.db');
    fetched = [];
    updated = [];
    on = true;
  });
  tearDown(() {
    db.close();
    tmp.deleteSync(recursive: true);
  });

  int link(String url) =>
      db.insertClip(type: ContentType.link, content: utf8.encode(url), mime: 'text/plain', preview: url, nowMs: ++at).id;

  LinkPreviews previews({String status = 'ok'}) => LinkPreviews(
        db: db,
        enabled: () => on,
        onUpdated: updated.add,
        fetch: (u) async {
          fetched.add('$u');
          return (status: status, title: status == 'ok' ? 'Title of $u' : null, description: null, icon: null);
        },
      );

  test('a link is fetched once and never retried, whatever came back (P08-02)', () async {
    final id = link('https://react.dev/');
    final p = previews(status: 'timeout');
    await p.ensure(id);
    await p.ensure(id);
    expect(fetched, ['https://react.dev/']);
    expect(updated, isEmpty); // only ok re-lists
  });

  test('off means no fetch (P08-01); non-links are skipped', () async {
    on = false;
    await previews().ensure(link('https://a.dev/'));
    on = true;
    await previews().ensure(db.insertClip(type: ContentType.text, content: utf8.encode('t'), mime: 'text/plain',
        preview: 't', nowMs: ++at).id);
    expect(fetched, isEmpty);
  });

  test('the backfill takes the 60 newest links without a preview (P08-03)', () async {
    for (var i = 0; i < 65; i++) {
      link('https://site$i.dev/');
    }
    await previews().backfill();
    expect(fetched.length, 60);
    expect(fetched.first, 'https://site64.dev/');
    await previews().backfill();
    expect(fetched.length, 65);
  });

  test('with previews on, the summary carries the title; off, it does not (P08-08)', () async {
    final id = link('https://react.dev/');
    await previews().ensure(id);
    expect(updated, [id]);
    expect(db.queryClips(const ClipQuery(previews: true)).single.previewTitle, 'Title of https://react.dev/');
    expect(db.queryClips(const ClipQuery()).single.previewTitle, isNull);
  });
}
