import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/panel/edit_view.dart';
import 'package:clippy_desktop/panel/panel_model.dart';
import 'package:clippy_desktop/panel/panel_view.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  late ClippyDb db;
  late PanelModel model;
  final calls = <String>[];
  var at = 0;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-edit-');
    db = ClippyDb.open('${tmp.path}/c.db');
    model = PanelModel(db: db, toastFor: const Duration(milliseconds: 10));
    calls.clear();
    at = 0;
  });
  tearDown(() {
    model.dispose();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  int add(String s, {ContentType type = ContentType.text, String mime = 'text/plain', String? preview}) => db
      .insertClip(type: type, content: utf8.encode(s), mime: mime, preview: preview ?? s, sourceApp: 'com.slack.Slack',
          nowMs: DateTime.now().subtract(const Duration(minutes: 13)).millisecondsSinceEpoch + ++at)
      .id;

  Future<void> pump(WidgetTester t) async {
    t.view.physicalSize = const Size(1920, 380);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    model.refresh();
    await t.pumpWidget(MaterialApp(
      theme: clippyTheme(ClippyColors.oled()),
      home: Scaffold(
        body: PanelView(
          model: model,
          db: db,
          controller: ScrollController(),
          panelChord: 'Ctrl+Alt+Shift+V',
          on: PanelCallbacks(paste: (id, mode) => calls.add('paste $id'), hide: () => calls.add('hide')),
        ),
      ),
    ));
  }

  Future<void> ctrl(WidgetTester t, LogicalKeyboardKey k) async {
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(k);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
  }

  String editorText(WidgetTester t) =>
      t.widget<EditableText>(find.descendant(of: find.byType(EditView), matching: find.byType(EditableText))).controller.text;

  testWidgets('Ctrl+E opens the editor for text, link, code and emoji (P05-01)', (t) async {
    for (final (type, s) in [
      (ContentType.text, 'words'),
      (ContentType.link, 'https://a.dev'),
      (ContentType.code, 'ls -la'),
      (ContentType.emoji, '🫠'),
    ]) {
      final id = add(s, type: type);
      await pump(t);
      model.select(id);
      await t.pump();
      await ctrl(t, LogicalKeyboardKey.keyE);
      await t.pump();
      expect(find.byType(EditView), findsOneWidget, reason: type.name);
      model.endEdit();
      await t.pump();
    }
  });

  // A colour opens colour detail instead (plan 3, test/panel/colour_detail_test.dart).
  testWidgets("image and file say edit isn't available (P05-09)", (t) async {
    for (final (type, name) in [(ContentType.image, 'image'), (ContentType.file, 'file')]) {
      final id = add('x$name', type: type, mime: type == ContentType.color ? 'text/plain' : 'application/octet-stream');
      await pump(t);
      model.select(id);
      await t.pump();
      await ctrl(t, LogicalKeyboardKey.keyE);
      expect(find.byType(EditView), findsNothing);
      expect(model.toast?.text, "Edit isn't available for $name clips");
      await t.pump(const Duration(milliseconds: 50));
    }
  });

  testWidgets('the editor shows the preview, then the full content; Save waits on "Loading…"; the caret ends at the end '
      '(P05-02)', (t) async {
    final full = 'x' * 300;
    final id = add(full, preview: full.substring(0, 280));
    await pump(t);
    model.startEdit(id);
    await t.pump(); // first frame: the preview
    expect(editorText(t), hasLength(280));
    expect(find.text('Loading…'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 1)); // the content arrives
    expect(editorText(t), hasLength(300));
    expect(find.text('Loading…'), findsNothing);
    final sel = t.widget<EditableText>(find.descendant(of: find.byType(EditView), matching: find.byType(EditableText)))
        .controller.selection;
    expect(sel.baseOffset, 300);
  });

  testWidgets('the meta line and counts read as in X§3.9 (P05-03 ~)', (t) async {
    final id = add('Flutter desktop on GTK\nWebSocket + mDNS on the LAN');
    await pump(t);
    model.startEdit(id);
    await t.pump();
    await t.pump(const Duration(milliseconds: 1)); // the content loads
    expect(find.text("13 min ago · you're editing a copy, and the original stays in history"), findsOneWidget);
    expect(find.text('2 lines · 50 characters'), findsOneWidget);
  });

  testWidgets('code and links edit in Ubuntu Sans Mono; short content gets a one-line box (P05-07)', (t) async {
    final code = add('ls -la', type: ContentType.code);
    await pump(t);
    model.startEdit(code);
    await t.pump();
    await t.pump(const Duration(milliseconds: 1)); // the content loads
    final e = t.widget<EditableText>(find.descendant(of: find.byType(EditView), matching: find.byType(EditableText)));
    // One line to start, but Enter still adds a line (final review I2).
    expect((e.style.fontFamily, e.minLines, e.maxLines), ('Ubuntu Sans Mono', 1, null));
    expect(t.getSize(find.descendant(of: find.byType(EditView), matching: find.byType(EditableText))).height,
        lessThan(30));
    model.endEdit();
    final long = add('line one\nline two');
    model.startEdit(long);
    await t.pump();
    await t.pump(const Duration(milliseconds: 1)); // the content loads
    final e2 = t.widget<EditableText>(find.descendant(of: find.byType(EditView), matching: find.byType(EditableText)));
    expect((e2.style.fontFamily, e2.maxLines), ('Ubuntu Sans', null));
  });

  testWidgets('Ctrl+S saves an edited copy and returns to the list with it selected (P05-04)', (t) async {
    final id = add('draft');
    await pump(t);
    model.startEdit(id);
    await t.pump();
    await t.pump(const Duration(milliseconds: 1)); // the content loads
    await t.enterText(find.descendant(of: find.byType(EditView), matching: find.byType(EditableText)), 'draft, edited');
    await ctrl(t, LogicalKeyboardKey.keyS);
    expect(model.view, PanelScreen.list);
    expect((model.selected?.preview, model.selected?.sourceApp), ('draft, edited', 'Clippy (edited)'));
    expect(db.queryClips(const ClipQuery()), hasLength(2)); // the original stays
    expect(calls, isEmpty);
  });

  testWidgets('Ctrl+Enter saves and pastes the new copy (Call 12, P05-05)', (t) async {
    final id = add('draft');
    await pump(t);
    model.startEdit(id);
    await t.pump();
    await t.pump(const Duration(milliseconds: 1)); // the content loads
    await t.enterText(find.descendant(of: find.byType(EditView), matching: find.byType(EditableText)), 'new copy');
    await ctrl(t, LogicalKeyboardKey.enter);
    final copy = db.queryClips(const ClipQuery()).firstWhere((c) => c.preview == 'new copy').id;
    expect(calls, ['paste $copy']);
  });

  testWidgets('Esc and Cancel leave without saving (P05-06)', (t) async {
    final id = add('draft');
    await pump(t);
    model.startEdit(id);
    await t.pump();
    await t.pump(const Duration(milliseconds: 1)); // the content loads
    await t.enterText(find.descendant(of: find.byType(EditView), matching: find.byType(EditableText)), 'changed');
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    expect(model.view, PanelScreen.list);
    model.startEdit(id);
    await t.pump();
    await t.pump(const Duration(milliseconds: 1)); // the content loads
    await t.tap(find.text('Cancel'));
    await t.pump();
    expect(model.view, PanelScreen.list);
    expect(db.queryClips(const ClipQuery()), hasLength(1));
    expect(calls, isEmpty); // Esc left the editor; it didn't hide the panel
  });

  testWidgets('the draft survives hide and show (Call 17, Review Focus 3)', (t) async {
    final id = add('draft');
    await pump(t);
    model.startEdit(id);
    await t.pump();
    await t.pump(const Duration(milliseconds: 1)); // the content loads
    await t.enterText(find.descendant(of: find.byType(EditView), matching: find.byType(EditableText)), 'half done');
    await t.pumpWidget(const SizedBox.shrink()); // hidden: the tree is unmounted
    model.onHidden();
    await pump(t); // shown again
    await t.pump();
    expect(editorText(t), 'half done');
  });

  testWidgets("while editing, typing goes to the editor and the search field doesn't take it (P03-23 ~)", (t) async {
    final id = add('draft');
    add('other');
    await pump(t);
    model.startEdit(id);
    await t.pump();
    await t.pump(const Duration(milliseconds: 1)); // the content loads
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'editor');
    final selected = model.selectedId;
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight); // moves the caret, not the strip
    expect(model.selectedId, selected);
    expect(model.query, '');
  });
}
