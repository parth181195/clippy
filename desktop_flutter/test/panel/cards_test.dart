import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/panel/cards/clip_card.dart';
import 'package:clippy_desktop/panel/cards/stage.dart';
import 'package:clippy_desktop/panel/clip_image.dart';
import 'package:clippy_desktop/ui/glyphs.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

Uint8List png(int w, int h) => Uint8List.fromList(img.encodePng(img.Image(width: w, height: h)));

void main() {
  late Directory tmp;
  late ClippyDb db;
  final now = DateTime(2026, 11, 6, 18, 0);
  var at = 0;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-cards-');
    db = ClippyDb.open('${tmp.path}/c.db');
    at = 0;
  });
  tearDown(() {
    db.close();
    tmp.deleteSync(recursive: true);
  });

  ClipSummary clip(String text,
      {ContentType type = ContentType.text, String? app, String? device, int minutesAgo = 26, String mime = 'text/plain'}) {
    final id = db
        .insertClip(type: type, content: utf8.encode(text), mime: mime, preview: text, sourceApp: app,
            sourceDeviceName: device, nowMs: now.subtract(Duration(minutes: minutesAgo)).millisecondsSinceEpoch + at++)
        .id;
    return db.queryClips(const ClipQuery()).firstWhere((c) => c.id == id);
  }

  ClipSummary image({int w = 1280, int h = 400, int? tw, int? th, String? app = 'org.gnome.Screenshot'}) {
    final id = db
        .insertClip(type: ContentType.image, content: png(w, h), mime: 'image/png', preview: 'Image $w×$h', sourceApp: app,
            nowMs: now.subtract(const Duration(minutes: 18)).millisecondsSinceEpoch + at++)
        .id;
    if (tw != null) db.setThumbnail(id, png(tw, th!));
    return db.queryClips(const ClipQuery()).firstWhere((c) => c.id == id);
  }

  final calls = <String>[];
  ClipCardActions actions({bool send = false, bool edit = true}) => ClipCardActions(
        onSend: send ? () => calls.add('send') : null,
        onFavourite: () => calls.add('fav'),
        onPin: () => calls.add('pin'),
        onEdit: edit ? () => calls.add('edit') : null,
        onDelete: () => calls.add('delete'),
      );

  Future<void> pump(WidgetTester t, Widget w) async {
    t.view.physicalSize = const Size(1920, 400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: clippyTheme(ClippyColors.oled()),
      home: Scaffold(body: Align(alignment: Alignment.topLeft, child: Padding(padding: const EdgeInsets.all(8), child: w))),
    ));
  }

  ClipCard card(ClipSummary c, {String query = '', int? hint, bool hovered = false, bool chosen = false, int? order,
          ClipCardActions? a}) =>
      ClipCard(db: db, clip: c, query: query, hint: hint, hovered: hovered, chosen: chosen, order: order,
          actions: a ?? actions(), now: now);

  testWidgets('the band shows the app name and "time · language" (X§3.2.1, P03-28)', (t) async {
    await pump(t, card(clip('git status\ngit push', type: ContentType.code, app: 'com.mitchellh.ghostty')));
    expect(find.text('Ghostty'), findsOneWidget);
    expect(find.text('26 min ago · bash'), findsOneWidget);
    expect(find.text('G'), findsOneWidget); // the app tile
  });

  testWidgets('a phone clip shows the device name, the time and the phone glyph', (t) async {
    await pump(t, card(clip('from the phone', device: 'Pixel 8', minutesAgo: 7)));
    expect(find.text('Pixel 8'), findsOneWidget);
    expect(find.text('7 min ago'), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is GlyphIcon && w.glyph == Glyph.phone), findsOneWidget);
  });

  testWidgets('a clip with no app shows the time as the name and no tile', (t) async {
    await pump(t, card(clip('plain', minutesAgo: 13)));
    expect(find.text('13 min ago'), findsOneWidget);
    expect(find.byKey(const ValueKey('app-tile')), findsNothing);
  });

  testWidgets('the star shows only on favourites', (t) async {
    final c = clip('fav me', app: 'com.slack.Slack');
    await pump(t, card(c));
    expect(find.byWidgetPredicate((w) => w is GlyphIcon && w.glyph == Glyph.star), findsNothing);
    db.toggleFavorite(c.id);
    await pump(t, card(db.queryClips(const ClipQuery()).single));
    expect(find.byWidgetPredicate((w) => w is GlyphIcon && w.glyph == Glyph.star && w.filled), findsOneWidget);
  });

  testWidgets('the Ctrl hint digit shows, except on the hovered card (Call 7)', (t) async {
    final c = clip('hint', app: 'com.slack.Slack');
    await pump(t, card(c, hint: 3));
    expect(find.text('3'), findsOneWidget);
    await pump(t, card(c, hint: 3, hovered: true));
    expect(find.text('3'), findsNothing);
  });

  testWidgets('the hover bar has send, favourite, pin, edit and delete; edit only for text, code and link; '
      'no send while onSend is null (P03-26)', (t) async {
    Set<Glyph> bar() => {
          for (final w in t.widgetList<GlyphIcon>(
              find.descendant(of: find.byKey(const ValueKey('hover-bar')), matching: find.byType(GlyphIcon))))
            w.glyph,
        };
    await pump(t, card(clip('text'), hovered: true, a: actions(send: true)));
    expect(bar(), {Glyph.phone, Glyph.star, Glyph.pin, Glyph.edit, Glyph.trash});
    await pump(t, card(clip('text 2'), hovered: true));
    expect(bar(), {Glyph.star, Glyph.pin, Glyph.edit, Glyph.trash});
    await pump(t, card(image(tw: 320, th: 100), hovered: true));
    expect(bar(), {Glyph.star, Glyph.pin, Glyph.trash});
    calls.clear();
    await t.tap(find.descendant(of: find.byKey(const ValueKey('hover-bar')), matching: find.byWidgetPredicate(
        (w) => w is GlyphIcon && w.glyph == Glyph.pin)));
    expect(calls, ['pin']);
  });

  testWidgets('a chosen card shows its order badge and no hover bar (X§3.2.1)', (t) async {
    await pump(t, card(clip('chosen'), hovered: true, chosen: true, order: 2));
    expect(find.text('2'), findsOneWidget);
    expect(find.byKey(const ValueKey('hover-bar')), findsNothing);
    expect(find.byKey(const ValueKey('chosen-ring')), findsOneWidget);
  });

  testWidgets('text clamps to 9 lines, code to 9 lines with no wrap, the link path to 8 (X§4)', (t) async {
    await pump(t, card(clip(List.filled(30, 'word').join(' '))));
    expect(t.widget<RichText>(find.byKey(const ValueKey('text-body'))).maxLines, 9);
    await pump(t, card(clip(List.filled(20, 'cargo build --release').join('\n'), type: ContentType.code)));
    final lines = t.widgetList<RichText>(
        find.descendant(of: find.byKey(const ValueKey('code-body')), matching: find.byType(RichText)));
    expect(lines, hasLength(9));
    expect(lines.every((l) => l.maxLines == 1 && !l.softWrap), isTrue);
    await pump(t, card(clip('https://vercel.com/blog/building-an-interactive-3d-event-badge', type: ContentType.link)));
    expect(find.text('vercel.com'), findsOneWidget);
    expect(t.widget<RichText>(find.byKey(const ValueKey('link-path'))).maxLines, 8);
  });

  testWidgets('a colour card fills with the colour and inks the hex by luminance (P05-13)', (t) async {
    await pump(t, card(clip('#E95678', type: ContentType.color)));
    final body = t.widget<Container>(find.byKey(const ValueKey('color-body')));
    expect((body.decoration as BoxDecoration).color, const Color(0xFFE95678));
    expect(t.widget<Text>(find.text('#E95678')).style!.color, const Color(0xFF000000));
  });

  testWidgets("an image card decodes its thumbnail at the card's size and shows a placeholder until then (P05-16)",
      (t) async {
    await pump(t, card(image(tw: 320, th: 100))); // 1280×400 → 460 wide
    final resize = t.widget<Image>(find.byType(Image)).image as ResizeImage;
    expect((resize.imageProvider is ClipThumbnail, resize.width, resize.height, resize.policy),
        (true, 460, 224, ResizeImagePolicy.fit));
    expect(find.byKey(const ValueKey('image-placeholder')), findsOneWidget); // not decoded yet
    await pump(t, card(image(w: 64, h: 64, app: null))); // no thumbnail yet: never the full image
    expect(find.byType(Image), findsNothing);
    expect(find.byKey(const ValueKey('image-placeholder')), findsOneWidget);
  });

  testWidgets('a file card shows the glyph, the name and "3.4 MB · JPEG" (P05-14)', (t) async {
    final f = db.insertClip(type: ContentType.file, content: Uint8List(3565158), mime: 'image/jpeg', preview: 'IMG.jpg',
        sourceDeviceName: 'Pixel 8', nowMs: now.millisecondsSinceEpoch).id;
    await pump(t, card(db.queryClips(const ClipQuery()).firstWhere((c) => c.id == f)));
    expect(find.text('IMG.jpg'), findsOneWidget);
    expect(find.text('3.4 MB · JPEG'), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is GlyphIcon && w.glyph == Glyph.file), findsOneWidget);
  });

  test("the stage's secondary per type, with the plan's calls (X§3.2.2, Calls 2–5)", () {
    expect([for (final t in ContentType.values) stageSecondaryFor(t)?.label], [
      'Edit', // text
      'Open', // image
      'Open link', // link
      'Edit', // code
      'Details', // colour: opens colour detail, Space (plan 3)
      'Copy only', // emoji
      'Open', // file
    ]);
    expect(stageSecondaryFor(ContentType.link)!.keys, 'Ctrl O');
  });

  Stage stage(ClipSummary c, {String query = '', bool send = false}) => Stage(
        db: db,
        clip: c,
        query: query,
        width: 620,
        now: now,
        actions: StageActions(
          onPaste: () => calls.add('paste'),
          secondary: switch (stageSecondaryFor(c.type)) {
            final s? => (label: s.label, keys: s.keys, run: () => calls.add(s.label)),
            null => null,
          },
          send: send ? (label: 'Send to Pixel 8', run: () => calls.add('send')) : null,
        ),
        bar: actions(),
      );

  testWidgets('the link stage shows the domain as its title, the path, Paste and Open link (Call 1)', (t) async {
    calls.clear();
    await pump(t, stage(clip('https://vercel.com/blog/badge', type: ContentType.link, app: 'google-chrome', minutesAgo: 0)));
    expect(find.text('Chrome · Just now · vercel.com'), findsOneWidget);
    expect(find.text('vercel.com'), findsOneWidget);
    expect(find.text('vercel.com/blog/badge'), findsOneWidget);
    await t.tap(find.text('Paste'));
    await t.tap(find.text('Open link'));
    expect(calls, ['paste', 'Open link']);
    expect(find.textContaining('Send to'), findsNothing); // M5
  });

  testWidgets('the stage image box is min(aspect × 272, 340) wide', (t) async {
    await pump(t, stage(image(tw: 320, th: 100)));
    expect(t.getSize(find.byKey(const ValueKey('stage-media'))).width, 340);
    await pump(t, stage(image(w: 1080, h: 2400, tw: 144, th: 320)));
    expect(t.getSize(find.byKey(const ValueKey('stage-media'))).width, 122); // round(0.45 × 272)
  });

  testWidgets("the stage's W × H comes from imageSize, not the thumbnail (Call 4)", (t) async {
    await pump(t, stage(image(tw: 320, th: 100)));
    expect(find.text('1280 × 400'), findsOneWidget);
    expect(find.text('Image'), findsOneWidget);
  });

  testWidgets('file and emoji stages draw content (Calls 2, 3)', (t) async {
    final f = db.insertClip(type: ContentType.file, content: Uint8List(2048), mime: 'application/pdf', preview: 'pass.pdf',
        nowMs: now.millisecondsSinceEpoch).id;
    await pump(t, stage(db.queryClips(const ClipQuery()).firstWhere((c) => c.id == f)));
    expect(find.text('pass.pdf'), findsOneWidget);
    expect(find.text('2.0 KB · PDF'), findsOneWidget);
    await pump(t, stage(clip('🫠', type: ContentType.emoji)));
    expect(find.text('🫠'), findsOneWidget);
    expect(find.text('Copy only'), findsOneWidget);
  });

  testWidgets('a 10 000-character text clip and a 1×10000 image render without overflow (Review Focus 5)', (t) async {
    final long = ClipSummary(id: 999, type: ContentType.text, preview: 'x' * 10000, sourceApp: 'x' * 500,
        isFavorite: true, isPinned: false, createdAt: now.millisecondsSinceEpoch, sourceDeviceName: null, hasThumbnail: false);
    await pump(t, card(long, hovered: true));
    await pump(t, stage(long));
    final tall = image(w: 1, h: 10000, tw: 1, th: 320);
    await pump(t, card(tall));
    await pump(t, stage(tall));
    expect(t.takeException(), isNull);
  });

  // Final review I3: VS Code on a CRLF file; the line-end used to throw.
  testWidgets('code with Windows line ends and Unicode line separators renders', (t) async {
    await pump(t, card(clip('one\r\ntwo\u2028three\r\n', type: ContentType.code)));
    expect(t.takeException(), isNull);
    final lines = t.widgetList<RichText>(
        find.descendant(of: find.byKey(const ValueKey('code-body')), matching: find.byType(RichText)));
    expect(lines.first.text.toPlainText(), 'one');
    await pump(t, stage(clip('a\r\nb', type: ContentType.code)));
    expect(t.takeException(), isNull);
  });

  // Mosaic (X§3.2.1, §3.3): the selected card shows the ring, the hover bar,
  // and no hint digit.
  testWidgets('a selected Mosaic card has the ring and the bar, and no hint', (t) async {
    await pump(t, ClipCard(db: db, clip: clip('sel'), query: '', hint: 4, selected: true, bandHeight: 40, height: 131,
        actions: actions(), now: now));
    expect(find.byKey(const ValueKey('chosen-ring')), findsOneWidget);
    expect(find.byKey(const ValueKey('hover-bar')), findsOneWidget);
    expect(find.text('4'), findsNothing);
  });
}
