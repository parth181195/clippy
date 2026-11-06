import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/data/settings_store.dart';
import 'package:clippy_desktop/panel/panel_model.dart';
import 'package:clippy_desktop/panel/panel_view.dart';
import 'package:clippy_desktop/settings/controls.dart';
import 'package:clippy_desktop/settings/settings_view.dart';
import 'package:clippy_desktop/ui/glyphs.dart';
import 'package:clippy_desktop/ui/primitives.dart';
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
    tmp = Directory.systemTemp.createTempSync('clippy-settings-');
    db = ClippyDb.open('${tmp.path}/c.db');
    model = PanelModel(db: db);
    store = SettingsStore(db);
    await store.update((s) => s.copyWith(theme: 'oled'));
    for (var i = 0; i < 3; i++) {
      db.insertClip(type: ContentType.text, content: utf8.encode('alpha $i'), mime: 'text/plain', preview: 'alpha $i',
          nowMs: i);
    }
  });
  tearDown(() {
    model.dispose();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  Future<void> pump(WidgetTester t, {List<SettingsSectionDef>? sections}) async {
    t.view.physicalSize = const Size(1920, 380);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    model.refresh();
    await t.pumpWidget(MaterialApp(
      theme: clippyTheme(ClippyColors.oled()),
      home: Scaffold(
        body: PanelView(model: model, db: db, settings: store, controller: ScrollController(), panelChord: '',
            settingsSections: sections,
            on: PanelCallbacks(paste: (_, _) {}, hide: () {}, settings: model.toggleSettings)),
      ),
    ));
    await t.pump();
    await t.pump();
  }

  Future<void> ctrlComma(WidgetTester t) async {
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.comma);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
    await t.pump();
  }

  List<String> nav(WidgetTester t) => [for (final n in t.widgetList<SettingsNavItem>(find.byType(SettingsNavItem))) n.title];
  String? current(WidgetTester t) =>
      t.widgetList<SettingsNavItem>(find.byType(SettingsNavItem)).where((n) => n.selected).firstOrNull?.title;

  testWidgets("Ctrl+, opens Settings; Esc goes back to the clips as they were (PX-17)", (t) async {
    await pump(t);
    await t.enterText(find.byType(EditableText), 'alp');
    await t.pump();
    model.select(model.clips[1].id);
    final sel = model.selectedId;
    await ctrlComma(t);
    expect(find.byKey(const ValueKey('settings-view')), findsOneWidget);
    expect(find.text('Esc to go back to clips'), findsOneWidget);
    expect(find.byKey(const ValueKey('footer')), findsNothing);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    await t.pump();
    expect(find.byKey(const ValueKey('settings-view')), findsNothing);
    expect((model.query, model.selectedId), ('alp', sel));
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'search');
  }, variant: linux);

  testWidgets('the gear opens it, Ctrl+, toggles it shut, Back closes it', (t) async {
    await pump(t);
    await t.tap(find.byWidgetPredicate((w) => w is IconBtn && w.glyph == Glyph.settings), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(find.byKey(const ValueKey('settings-view')), findsOneWidget);
    await ctrlComma(t);
    expect(find.byKey(const ValueKey('settings-view')), findsNothing);
    await ctrlComma(t);
    await t.tap(find.byKey(const ValueKey('settings-back')), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(find.byKey(const ValueKey('settings-view')), findsNothing);
  }, variant: linux);

  testWidgets("only the sections built so far: General, Shortcuts, Exclusions, Layout, Actions (PX-23)", (t) async {
    await pump(t);
    model.openSettings();
    await t.pump();
    expect(nav(t), ['General', 'Shortcuts', 'Exclusions', 'Layout', 'Actions']);
    for (final later in ['Devices', 'Two-factor codes', 'About']) {
      expect(find.text(later), findsNothing);
    }
  });

  testWidgets('↑/↓ change the section, wrapping, but not from a text field (PX-22)', (t) async {
    final sections = [
      SettingsSectionDef(id: 'general', title: 'General', description: '', build: (_) => const SizedBox()),
      SettingsSectionDef(
          id: 'layout',
          title: 'Layout',
          description: '',
          build: (_) => SettingsTextInput(key: const ValueKey('input'), value: '', onSubmitted: (_) {})),
      SettingsSectionDef(id: 'actions', title: 'Actions', description: '', build: (_) => const SizedBox()),
    ];
    await pump(t, sections: sections);
    model.openSettings();
    await t.pump();
    await t.pump();
    expect(current(t), 'General');
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pump();
    expect(current(t), 'Layout');
    await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await t.pump();
    expect(current(t), 'Actions');
    await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await t.pump();
    await t.tap(find.byKey(const ValueKey('input')), kind: PointerDeviceKind.mouse);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pump();
    expect(current(t), 'Layout');
  }, variant: linux);

  testWidgets('the section is remembered across hide and show, and across restarts (PX-23)', (t) async {
    await pump(t);
    model.openSettings();
    await t.pump();
    await t.tap(find.widgetWithText(SettingsNavItem, 'Layout'), kind: PointerDeviceKind.mouse);
    await t.pump();
    model.onHidden();
    await t.pumpWidget(const SizedBox()); // the tree unmounts on hide
    await pump(t);
    expect(current(t), 'Layout');
    expect(SettingsStore(db).value.uiSettingsSection, 'layout');
  }, variant: linux);
}
