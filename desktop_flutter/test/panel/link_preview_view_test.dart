import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/actions/open_clip.dart';
import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/data/settings_store.dart';
import 'package:clippy_desktop/links/previews.dart';
import 'package:clippy_desktop/panel/panel_model.dart';
import 'package:clippy_desktop/panel/panel_view.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  late ClippyDb db;
  late PanelModel model;
  var previewsOn = true;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-linkview-');
    db = ClippyDb.open('${tmp.path}/c.db');
    previewsOn = true;
    model = PanelModel(db: db, linkPreviews: () => previewsOn);
    db.insertClip(type: ContentType.text, content: utf8.encode('first'), mime: 'text/plain', preview: 'first', nowMs: 1);
  });
  tearDown(() {
    model.dispose();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  int link(String url) =>
      db.insertClip(type: ContentType.link, content: utf8.encode(url), mime: 'text/plain', preview: url, nowMs: 5).id;

  Future<void> pump(WidgetTester t, {SettingsStore? store}) async {
    t.view.physicalSize = const Size(1920, 380);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    model.refresh();
    await t.pumpWidget(MaterialApp(
      theme: clippyTheme(ClippyColors.oled()),
      home: Scaffold(
        body: PanelView(model: model, db: db, controller: ScrollController(), panelChord: '', settings: store,
            on: PanelCallbacks(paste: (_, _) {}, hide: () {})),
      ),
    ));
    await t.pump();
  }

  testWidgets('a fetched title shows on the card and the panel re-lists when it lands (P08-08)', (t) async {
    final id = link('https://vercel.com/blog/building-an-interactive-3d-event-badge');
    model.select(db.queryClips(const ClipQuery()).firstWhere((c) => c.id != id).id);
    await pump(t);
    model.select(db.queryClips(const ClipQuery()).firstWhere((c) => c.id != id).id); // the link is a card
    await t.pump();
    expect(find.text('Building an interactive 3D event badge'), findsNothing);
    final previews = LinkPreviews(
        db: db,
        enabled: () => previewsOn,
        onUpdated: (_) => model.refresh(),
        fetch: (_) async => (status: 'ok', title: 'Building an interactive 3D event badge', description: null, icon: null));
    await t.runAsync(() => previews.ensure(id));
    await t.pump();
    expect(find.text('Building an interactive 3D event badge'), findsOneWidget);
    expect(find.text('vercel.com'), findsOneWidget); // the domain line, 12 px
    previewsOn = false;
    model.refresh();
    await t.pump();
    expect(find.text('Building an interactive 3D event badge'), findsNothing);
  });

  testWidgets("Spotlight's list and detail use the title (B4)", (t) async {
    final id = link('https://vercel.com/blog/badge');
    db.savePreview(id, status: 'ok', title: 'A badge in 3D', nowMs: 9);
    final store = SettingsStore(db);
    await t.runAsync(() => store.update((s) => s.copyWith(layout: 'spotlight', theme: 'oled')));
    model.refresh();
    model.select(id);
    await pump(t, store: store);
    expect(find.text('A badge in 3D · vercel.com'), findsOneWidget); // the row, with its real domain
    expect(find.text('A badge in 3D'), findsOneWidget); // the detail's title
    expect(find.text('https://vercel.com/blog/badge'), findsOneWidget);
  });

  test('only http and https open (P08-09)', () {
    expect([for (final u in ['https://a.dev', 'http://a.dev/x', 'javascript:alert(1)', 'file:///etc/passwd', 'ftp://a'])
      isWebLink(u)], [true, true, false, false, false]);
  });
}
