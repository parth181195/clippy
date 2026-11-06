import 'dart:io';

import 'package:clippy_desktop/codes/codes_service.dart';
import 'package:clippy_desktop/codes/otp.dart';
import 'package:clippy_desktop/codes/safe_storage.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/data/settings_store.dart';
import 'package:clippy_desktop/panel/panel_model.dart';
import 'package:clippy_desktop/settings/codes_section.dart';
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
  late CodesService codes;
  final linux = TargetPlatformVariant.only(TargetPlatform.linux);

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-codessection-');
    db = ClippyDb.open('${tmp.path}/c.db');
    model = PanelModel(db: db, hasCodes: true);
    store = SettingsStore(db);
    codes = CodesService(db: db, storage: SafeStorage.withPassword('pw'), settings: () => store.value,
        writeText: (_) async {}, readText: () async => null);
    final id = codes.add(const CodeInput(issuer: 'Acme', account: 'me', secret: 'JBSWY3DPEHPK3PXP', kind: OtpKind.totp,
        algorithm: OtpAlgorithm.sha1, digits: 6, period: 30)).id!;
    codes.add(const CodeInput(issuer: 'Bank', account: 'me', secret: 'GEZDGNBVGY3TQOJQ', kind: OtpKind.totp,
        algorithm: OtpAlgorithm.sha1, digits: 6, period: 30));
    codes.setPinned(id, true);
  });
  tearDown(() {
    codes.dispose();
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
      home: Scaffold(body: CodesSection(deps: SettingsDeps(model: model, store: store, db: db, codes: codes))),
    ));
    await t.pump();
  }

  testWidgets('the counts, Manage, Import and Add, and the three switches (P09-38)', (t) async {
    await pump(t);
    expect(find.text('2 codes · 1 pinned'), findsOneWidget);
    expect(find.text('not set'), findsOneWidget); // the open-codes chord (P09-38)
    store.update((x) => x.copyWith(hotkeyCodes: 'Ctrl+Alt+O'));
    await t.pump();
    expect(find.text('Ctrl Alt O'), findsOneWidget);
    codes.delete(codes.list().last.id); // any change re-reads the counts (P09-39)
    await t.pump();
    expect(find.text('1 code · 1 pinned'), findsOneWidget);
    await t.tap(find.text('Manage list →'), kind: PointerDeviceKind.mouse);
    expect((model.view, model.isCodesScreen), (PanelScreen.codesManage, true));
    model.closeCodesScreen();
    expect(model.view, PanelScreen.settings);
    await t.tap(find.byKey(const ValueKey('toggle-clear-clipboard')), kind: PointerDeviceKind.mouse);
    await t.tap(find.byKey(const ValueKey('toggle-mask-codes')), kind: PointerDeviceKind.mouse);
    await t.tap(find.byKey(const ValueKey('toggle-next-code')), kind: PointerDeviceKind.mouse);
    await t.pump();
    final s = store.value;
    expect((s.codesClearClipboard, s.codesMask, s.codesShowNext), (false, true, false));
  }, variant: linux);
}
