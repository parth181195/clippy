import 'dart:io';

import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/data/settings_store.dart';
import 'package:clippy_desktop/panel/panel_model.dart';
import 'package:clippy_desktop/settings/exclusions_section.dart';
import 'package:clippy_desktop/settings/sections.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  late ClippyDb db;
  late PanelModel model;
  late SettingsStore store;
  final linux = TargetPlatformVariant.only(TargetPlatform.linux);
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-excl-');
    db = ClippyDb.open('${tmp.path}/c.db');
    model = PanelModel(db: db);
    store = SettingsStore(db);
  });
  tearDown(() {
    model.dispose();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  Future<void> pump(WidgetTester t) async {
    t.view.physicalSize = const Size(1700, 380);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: clippyTheme(ClippyColors.oled()),
      home: Scaffold(
        body: SingleChildScrollView(
          child: ExclusionsSection(
            deps: SettingsDeps(model: model, store: store, db: db),
            detect: () => [(appId: 'org.keepassxc.KeePassXC', name: 'KeePassXC'), (appId: 'io.ente.auth', name: 'Ente Auth')],
          ),
        ),
      ),
    ));
    await t.pump();
  }

  test('addExcludedApp trims and lower-cases, and refuses empties and repeats (P06-07)', () {
    final before = db.excludedApps().length;
    expect(db.addExcludedApp('  Org.Gnome.Seahorse.Application '), true);
    expect(db.excludedApps(), contains('org.gnome.seahorse.application'));
    expect(db.addExcludedApp('org.gnome.seahorse.application'), false);
    expect(db.addExcludedApp('   '), false);
    db.removeExcludedApp('org.gnome.seahorse.application');
    expect(db.excludedApps().length, before);
  });

  testWidgets('the count, ×, Add on Enter, and a detected chip excludes in one click', (t) async {
    await pump(t);
    final n = db.excludedApps().length;
    expect(find.text('$n apps excluded'), findsOneWidget);
    // Ente Auth is excluded by default (v0.4.2's migration), so only KeePassXC is offered.
    expect(find.text('Ente Auth'), findsNothing);
    await t.tap(find.text('KeePassXC'), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(db.excludedApps(), contains('org.keepassxc.keepassxc'));
    expect(find.text('KeePassXC'), findsNothing);
    expect(find.text('${n + 1} apps excluded'), findsOneWidget);
    await t.enterText(find.byType(EditableText), ' Com.Example.Vault ');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump();
    expect(db.excludedApps(), contains('com.example.vault'));
    await t.tap(find.byKey(const ValueKey('remove-com.example.vault')), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(db.excludedApps(), isNot(contains('com.example.vault')));
  }, variant: linux);

  testWidgets('skip sensitive copies saves', (t) async {
    await pump(t);
    expect(store.value.skipSensitive, true);
    await t.tap(find.byKey(const ValueKey('toggle-sensitive')), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(store.value.skipSensitive, false);
  }, variant: linux);
}
