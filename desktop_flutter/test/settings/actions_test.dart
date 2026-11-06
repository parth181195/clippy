import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/actions/run_action.dart';
import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/data/settings_store.dart';
import 'package:clippy_desktop/panel/cards/stage.dart';
import 'package:clippy_desktop/panel/panel_model.dart';
import 'package:clippy_desktop/panel/panel_view.dart';
import 'package:clippy_desktop/settings/actions_section.dart';
import 'package:clippy_desktop/settings/controls.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  late ClippyDb db;
  late PanelModel model;
  late SettingsStore store;
  final linux = TargetPlatformVariant.only(TargetPlatform.linux);
  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('clippy-actions-');
    db = ClippyDb.open('${tmp.path}/c.db');
    model = PanelModel(db: db);
    store = SettingsStore(db);
    await store.update((s) => s.copyWith(theme: 'oled', uiSettingsSection: 'actions'));
    db.insertClip(type: ContentType.text, content: utf8.encode('hello'), mime: 'text/plain', preview: 'hello', nowMs: 1);
  });
  tearDown(() {
    model.dispose();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  Future<void> pump(WidgetTester t) async {
    t.view.physicalSize = const Size(1920, 380);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    model.refresh();
    model.openSettings();
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PanelView(model: model, db: db, settings: store, controller: ScrollController(), panelChord: '',
            on: PanelCallbacks(paste: (_, _) {}, hide: () {}, settings: model.toggleSettings,
                runAction: (_, _) async => const ActionOk())),
      ),
    ));
    await t.pump();
    await t.pump();
  }

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.tap(f, kind: PointerDeviceKind.mouse);
    await t.pump();
  }

  testWidgets("each type's actions; the built-in one says so and has no Remove", (t) async {
    await pump(t);
    await tap(t, find.text('Link'));
    expect(find.text('Open in browser'), findsOneWidget);
    expect(find.text('Built in'), findsOneWidget);
    expect(find.byKey(const ValueKey('remove-action')), findsNothing);
    await tap(t, find.text('Text'));
    expect(find.text('No actions for text clips yet.'), findsOneWidget);
  }, variant: linux);

  testWidgets('Add: a name and a command, Enter saves, and the menu has it at once', (t) async {
    await pump(t);
    await tap(t, find.text('Text'));
    await tap(t, find.text('Add'));
    await t.enterText(find.descendant(of: find.byKey(const ValueKey('action-name')), matching: find.byType(EditableText)),
        'Shout');
    await t.enterText(
        find.descendant(of: find.byKey(const ValueKey('action-command')), matching: find.byType(EditableText)),
        'tr a-z A-Z');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump();
    final a = db.actionsFor(ContentType.text).single;
    expect((a.label, a.kind, a.command), ('Shout', 'run_command', 'tr'));
    expect(a.args, ['a-z', 'A-Z']);
    expect(find.text('Shout'), findsOneWidget);
    expect(find.text('tr a-z A-Z <clip>'), findsOneWidget);
    // Back to the clips: the right-click menu lists it.
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    await t.pump();
    await t.tap(find.byType(Stage), buttons: kSecondaryButton, kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(find.text('Shout'), findsOneWidget);
  }, variant: linux);

  testWidgets('a name is optional; without a command nothing is added', (t) async {
    await pump(t);
    await tap(t, find.text('Code'));
    await tap(t, find.text('Add'));
    await t.enterText(find.descendant(of: find.byKey(const ValueKey('action-name')), matching: find.byType(EditableText)),
        'Nothing');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump();
    expect(db.actionsFor(ContentType.code), isEmpty);
    await t.enterText(
        find.descendant(of: find.byKey(const ValueKey('action-name')), matching: find.byType(EditableText)), '');
    await t.enterText(
        find.descendant(of: find.byKey(const ValueKey('action-command')), matching: find.byType(EditableText)), 'code');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump();
    expect(db.actionsFor(ContentType.code).single.label, 'code');
  }, variant: linux);

  testWidgets('Remove takes a custom action out (PX-14)', (t) async {
    db.insertAction(type: ContentType.text, label: 'Shout', command: 'tr', args: ['a-z', 'A-Z']);
    await pump(t);
    await tap(t, find.text('Text'));
    await tap(t, find.byKey(const ValueKey('remove-action')));
    expect(db.actionsFor(ContentType.text), isEmpty);
    expect(find.text('Shout'), findsNothing);
  }, variant: linux);

  test('a command line splits into the program and its arguments', () {
    expect(splitCommand('  tr  a-z A-Z ')?.$1, 'tr');
    expect(splitCommand('  tr  a-z A-Z ')?.$2, ['a-z', 'A-Z']);
    expect(splitCommand('code')?.$2, isEmpty);
    expect(splitCommand('   '), null);
  });

  // Final review: Cancel left the old fields behind, saved by the next Add.
  testWidgets("a cancelled form's text isn't saved by the next Add; Name takes focus", (t) async {
    await pump(t);
    await tap(t, find.text('Text'));
    await tap(t, find.text('Add'));
    await t.pump();
    expect(FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<SettingsTextInput>()?.key,
        const ValueKey('action-name'));
    await t.enterText(find.descendant(of: find.byKey(const ValueKey('action-name')), matching: find.byType(EditableText)),
        'First');
    await t.enterText(
        find.descendant(of: find.byKey(const ValueKey('action-command')), matching: find.byType(EditableText)), 'rm -rf');
    await tap(t, find.text('Cancel'));
    await tap(t, find.text('Add'));
    await t.enterText(find.descendant(of: find.byKey(const ValueKey('action-name')), matching: find.byType(EditableText)),
        'Second');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump();
    expect(db.actionsFor(ContentType.text), isEmpty);
  }, variant: linux);
}
