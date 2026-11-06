import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/panel/layouts/layout.dart';
import 'package:clippy_desktop/panel/layouts/list_row.dart';
import 'package:clippy_desktop/ui/glyphs.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('middleTruncate keeps both ends (X§3.3)', () {
    expect(middleTruncate('github.com/parth181195/clippy', 40), 'github.com/parth181195/clippy');
    expect(middleTruncate('abcdefghij', 7), 'abc…hij');
    expect(middleTruncate('abcdefghij', 6), 'abc…ij');
  });

  test('middleTruncate never splits a grapheme; RTL is safe (Review Focus 5)', () {
    const fam = '👨‍👩‍👧';
    expect(middleTruncate('$fam$fam$fam$fam$fam$fam', 4), '$fam$fam…$fam');
    expect(middleTruncate('שלום עולם וכל מה שבו', 9), 'שלום… שבו');
  });

  late Directory tmp;
  late ClippyDb db;
  final now = DateTime(2026, 11, 6, 18);
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-rows-');
    db = ClippyDb.open('${tmp.path}/c.db');
  });
  tearDown(() {
    db.close();
    tmp.deleteSync(recursive: true);
  });

  ClipSummary clip(String s, ContentType type, {String? app, String mime = 'text/plain', String? device}) {
    final id = db.insertClip(type: type, content: utf8.encode(s), mime: mime, preview: s, sourceApp: app,
        sourceDeviceName: device, nowMs: now.subtract(const Duration(minutes: 13)).millisecondsSinceEpoch).id;
    return db.summaryOf(id)!;
  }

  Future<void> pump(WidgetTester t, Widget row) async {
    t.view.physicalSize = const Size(600, 200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
        theme: clippyTheme(ClippyColors.oled()), home: Scaffold(body: Align(alignment: Alignment.topLeft, child: SizedBox(width: 500, child: row)))));
  }

  ListRow row(ClipSummary c, {bool selected = false, int? order, bool capsule = false, int? budget}) => ListRow(
      db: db, clip: c, query: '', selected: selected, order: order, capsule: capsule, now: now, labelBudget: budget,
      density: Density.comfortable, onTap: () {});

  testWidgets('leading slots and labels by type (X§3.3)', (t) async {
    await pump(t, row(clip('hello there', ContentType.text)));
    expect(find.text('Aa'), findsOneWidget);
    expect(find.text('hello there'), findsOneWidget);
    await pump(t, row(clip('{"a": 1}\nmore', ContentType.code)));
    expect(find.text('{}'), findsOneWidget);
    expect(find.text('{"a": 1}'), findsOneWidget); // the first line
    // Found by the V1 shot: a line of brackets says nothing (B3 and V1 show
    // the first line with words).
    await pump(t, row(clip('{\n  "layout": "cards",\n}', ContentType.code)));
    expect(find.text('"layout": "cards",'), findsOneWidget);
    await pump(t, row(clip('ls -la', ContentType.code)));
    expect(find.text('>_'), findsOneWidget);
    await pump(t, row(clip('https://www.github.com/parth181195/clippy', ContentType.link), budget: 20));
    expect(find.text('G'), findsOneWidget);
    expect(find.text('github.com…95/clippy'), findsOneWidget);
    await pump(t, row(clip('#E95678', ContentType.color)));
    expect(find.byKey(const ValueKey('colour-dot')), findsOneWidget);
    await pump(t, row(clip('a.pdf', ContentType.file, mime: 'application/pdf')));
    expect(find.byWidgetPredicate((w) => w is GlyphIcon && w.glyph == Glyph.file), findsOneWidget);
    expect(find.text('13 min ago'), findsOneWidget);
  });

  testWidgets('the source column: an app tile, or the phone glyph', (t) async {
    await pump(t, row(clip('x', ContentType.text, app: 'com.slack.Slack')));
    expect(find.text('S'), findsOneWidget);
    await pump(t, row(clip('y', ContentType.text, device: 'Pixel 8')));
    expect(find.byWidgetPredicate((w) => w is GlyphIcon && w.glyph == Glyph.phone), findsOneWidget);
  });

  testWidgets('a selected row inverts; a chosen row shows its number', (t) async {
    await pump(t, row(clip('x', ContentType.text), selected: true));
    final box = t.widget<Container>(find.byKey(const ValueKey('list-row')));
    expect((box.decoration! as BoxDecoration).color, ClippyColors.oled().stage);
    await pump(t, row(clip('y', ContentType.text), order: 2));
    expect(find.text('2'), findsOneWidget);
  });

  testWidgets('the capsule shows the source, type and size (X§3.12, no copy counts)', (t) async {
    await pump(t, row(clip('github.com/x', ContentType.link, app: 'com.mitchellh.ghostty'), selected: true, capsule: true));
    expect(find.text('Ghostty · Link · 12 characters'), findsOneWidget);
  });
}
