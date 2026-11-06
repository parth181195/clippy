import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/data/settings_store.dart';
import 'package:clippy_desktop/panel/panel_model.dart';
import 'package:clippy_desktop/panel/panel_view.dart';
import 'package:clippy_desktop/settings/controls.dart';
import 'package:clippy_desktop/ui/tokens.dart';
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
    tmp = Directory.systemTemp.createTempSync('clippy-layout-');
    db = ClippyDb.open('${tmp.path}/c.db');
    model = PanelModel(db: db);
    store = SettingsStore(db);
    await store.update((s) => s.copyWith(theme: 'dark', uiSettingsSection: 'layout'));
    db.insertClip(type: ContentType.text, content: utf8.encode('a'), mime: 'text/plain', preview: 'a', nowMs: 1);
  });
  tearDown(() {
    model.dispose();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  /// [docked] is where the window was placed when it was last shown.
  Future<void> pump(WidgetTester t, {String docked = 'bottom', bool rgba = false}) async {
    t.view.physicalSize = const Size(1920, 380);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    model.refresh();
    model.openSettings();
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PanelView(model: model, db: db, settings: store, controller: ScrollController(), panelChord: '',
            docked: () => docked, translucentWindow: rgba,
            on: PanelCallbacks(paste: (_, _) {}, hide: () {}, settings: model.toggleSettings)),
      ),
    ));
    await t.pump();
    await t.pump();
  }

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.tap(f, kind: PointerDeviceKind.mouse);
    await t.pump();
  }

  Color panelBg(WidgetTester t) => t.widget<ColoredBox>(find.byKey(const ValueKey('panel-bg'))).color;

  testWidgets('the thumbnails pick a layout, and L cycles them', (t) async {
    await pump(t);
    expect(t.widget<LayoutPicker>(find.byType(LayoutPicker)).value, 'cards');
    await tap(t, find.byKey(const ValueKey('layout-thumb-sectioned')));
    expect(store.value.layout, 'sectioned');
    await t.sendKeyEvent(LogicalKeyboardKey.keyL);
    await t.pump();
    expect(store.value.layout, 'spotlight');
    await t.sendKeyEvent(LogicalKeyboardKey.keyL);
    await t.pump();
    expect(store.value.layout, 'cards');
  }, variant: linux);

  testWidgets('docked left or right, the picker is off with its note, and L does nothing', (t) async {
    await store.update((s) => s.copyWith(panelPosition: 'right'));
    await pump(t);
    expect(find.text('Docked left or right, the panel is a column'), findsOneWidget);
    expect(t.widget<LayoutPicker>(find.byType(LayoutPicker)).enabled, false);
    await tap(t, find.byKey(const ValueKey('layout-thumb-mosaic')));
    await t.sendKeyEvent(LogicalKeyboardKey.keyL);
    await t.pump();
    expect(store.value.layout, 'cards');
  }, variant: linux);

  testWidgets('density, theme and accent apply at once', (t) async {
    await pump(t);
    final dark = panelBg(t);
    // On Dark; on Light, Teal is under 3:1 and the ring keeps the ink (P03-18).
    await tap(t, find.byKey(const ValueKey('accent-Teal')));
    expect(store.value.uiAccent, '#5BC0BE');
    expect(ClippyColors.of(t.element(find.byKey(const ValueKey('panel-bg')))).ring, const Color(0xFF5BC0BE));
    await tap(t, find.text('Spacious'));
    expect(store.value.density, 'spacious');
    await tap(t, find.text('Light'));
    expect(store.value.theme, 'light');
    expect(panelBg(t), isNot(dark));
    expect(panelBg(t), ClippyColors.light().bg);
  }, variant: linux);

  testWidgets('a custom accent saves a hex, and says "Not a colour" otherwise', (t) async {
    await pump(t);
    final input = find.descendant(of: find.byKey(const ValueKey('accent-hex')), matching: find.byType(EditableText));
    await t.enterText(input, 'tomato');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump();
    expect(find.text('Not a colour'), findsOneWidget);
    expect(store.value.uiAccent, isNull);
    await t.enterText(input, '#3366ff');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump();
    expect(find.text('Not a colour'), findsNothing);
    expect(store.value.uiAccent, '#3366FF');
  }, variant: linux);

  testWidgets('position saves, and the panel keeps its shape until it next opens (P03-19)', (t) async {
    await pump(t);
    expect(find.text('Moves when the panel next opens'), findsOneWidget);
    await tap(t, find.text('Left'));
    expect(store.value.panelPosition, 'left');
    model.closeSettings();
    await t.pump();
    expect(find.byKey(const ValueKey('layout-cards')), findsOneWidget); // still shown at the bottom
    await pump(t, docked: 'left'); // the next show
    model.closeSettings();
    await t.pump();
    expect(find.byKey(const ValueKey('layout-vertical')), findsOneWidget);
  }, variant: linux);

  testWidgets('translucent: its next-start note, off for OLED, and 92% when the window has an RGBA visual (P03-20)',
      (t) async {
    await pump(t, rgba: true);
    expect(find.text('Applies when Clippy next starts'), findsOneWidget);
    expect(panelBg(t).a, closeTo(0.92, 0.001));
    await tap(t, find.byType(SettingsToggle));
    expect(store.value.windowTransparent, false);
    expect(panelBg(t).a, 1);
    await tap(t, find.byType(SettingsToggle));
    await tap(t, find.text('OLED'));
    expect(find.text('Not with OLED'), findsOneWidget);
    expect(t.widget<SettingsToggle>(find.byType(SettingsToggle)).enabled, false);
    expect(panelBg(t).a, 1);
  }, variant: linux);

  testWidgets('without an RGBA visual the panel stays opaque', (t) async {
    await pump(t);
    expect(store.value.windowTransparent, true);
    expect(panelBg(t).a, 1);
  });
}
