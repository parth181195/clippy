import 'dart:io';

import 'package:clippy_desktop/codes/codes_controller.dart';
import 'package:clippy_desktop/codes/codes_service.dart';
import 'package:clippy_desktop/codes/manage_view.dart';
import 'package:clippy_desktop/codes/otp.dart';
import 'package:clippy_desktop/codes/safe_storage.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/data/settings.dart';
import 'package:clippy_desktop/panel/panel_model.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  late ClippyDb db;
  late PanelModel model;
  late CodesService codes;
  late CodesController k;
  final linux = TargetPlatformVariant.only(TargetPlatform.linux);

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-manage-');
    db = ClippyDb.open('${tmp.path}/c.db');
    model = PanelModel(db: db, hasCodes: true);
    codes = CodesService(db: db, storage: SafeStorage.withPassword('pw'), settings: () => const Settings(),
        writeText: (_) async {}, readText: () async => null);
    k = CodesController(codes: codes, model: model, settings: () => const Settings(), pasteText: (_, _) {});
    for (final (issuer, kind, s) in [
      ('Acme', OtpKind.totp, 'JBSWY3DPEHPK3PXP'),
      ('Bank', OtpKind.hotp, 'GEZDGNBVGY3TQOJQ'),
      ('Steam', OtpKind.steam, 'MZXW6YTBOI'),
    ]) {
      codes.add(CodeInput(issuer: issuer, account: 'me', secret: s, kind: kind, algorithm: OtpAlgorithm.sha1,
          digits: kind == OtpKind.steam ? 5 : 6, period: 30));
    }
  });
  tearDown(() {
    k.dispose();
    codes.dispose();
    model.dispose();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  Future<void> pump(WidgetTester t) async {
    t.view.physicalSize = const Size(1920, 380);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    model.openCodesScreen(PanelScreen.codesManage);
    await t.pumpWidget(MaterialApp(
      theme: clippyTheme(ClippyColors.oled()),
      home: Scaffold(body: ManageView(controller: k)),
    ));
    await t.pump();
    await t.pump();
  }

  Future<void> key(WidgetTester t, LogicalKeyboardKey key, {bool alt = false, bool ctrl = false, bool shift = false}) async {
    if (alt) await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    if (ctrl) await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    if (shift) await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(key);
    if (shift) await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    if (ctrl) await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    if (alt) await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await t.pump();
  }

  List<String> order() => [for (final c in codes.list()) c.issuer];

  testWidgets('rows show the kind; F2 renames (Enter saves, Esc aborts) (P09-35)', (t) async {
    await pump(t);
    expect(find.text('TOTP · 30s'), findsOneWidget);
    expect(find.text('HOTP'), findsOneWidget);
    expect(find.text('Steam'), findsWidgets);
    await key(t, LogicalKeyboardKey.f2);
    await t.enterText(find.byType(EditableText), 'Acme Corp');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump();
    expect(order().first, 'Acme Corp');
    expect(find.textContaining('Acme Corp', findRichText: true), findsOneWidget); // the list re-read (P09-39)
    await key(t, LogicalKeyboardKey.f2);
    await t.enterText(find.byType(EditableText), 'nope');
    await key(t, LogicalKeyboardKey.escape);
    expect(order().first, 'Acme Corp');
    expect(model.view, PanelScreen.codesManage); // Esc left the rename, not the list
  }, variant: linux);

  testWidgets('Alt+↓ and Alt+↑ reorder; Ctrl Shift P pins', (t) async {
    await pump(t);
    await key(t, LogicalKeyboardKey.arrowDown, alt: true);
    expect(order(), ['Bank', 'Acme', 'Steam']);
    await key(t, LogicalKeyboardKey.arrowUp, alt: true);
    expect(order(), ['Acme', 'Bank', 'Steam']);
    await key(t, LogicalKeyboardKey.arrowDown);
    await key(t, LogicalKeyboardKey.arrowDown);
    await key(t, LogicalKeyboardKey.keyP, ctrl: true, shift: true);
    expect(order().first, 'Steam');
  }, variant: linux);

  testWidgets('Del asks; Del or Enter confirms; Esc keeps it', (t) async {
    await pump(t);
    await key(t, LogicalKeyboardKey.delete);
    expect(find.text('Delete Acme? Press Del or Enter again.'), findsOneWidget);
    await key(t, LogicalKeyboardKey.escape);
    expect(order(), hasLength(3));
    await key(t, LogicalKeyboardKey.delete);
    await key(t, LogicalKeyboardKey.enter);
    expect(order(), ['Bank', 'Steam']);
  }, variant: linux);

  testWidgets('Add and Import from Manage: buttons and keys (P09-26, P09-36)', (t) async {
    await pump(t);
    await key(t, LogicalKeyboardKey.keyO, ctrl: true, shift: true);
    expect(model.view, PanelScreen.codesImport);
    model.openCodesScreen(PanelScreen.codesManage);
    await t.pump();
    await t.tap(find.text('Add'), kind: PointerDeviceKind.mouse);
    expect(model.view, PanelScreen.codesAdd);
  }, variant: linux);

  // Final review (M4), C2: auto-repeat alternated ask and delete.
  testWidgets('holding Del asks once and deletes nothing', (t) async {
    await pump(t);
    await t.sendKeyDownEvent(LogicalKeyboardKey.delete);
    for (var i = 0; i < 6; i++) {
      await t.sendKeyRepeatEvent(LogicalKeyboardKey.delete);
      await t.pump();
    }
    await t.sendKeyUpEvent(LogicalKeyboardKey.delete);
    await t.pump();
    expect(order(), hasLength(3));
    expect(find.text('Delete Acme? Press Del or Enter again.'), findsOneWidget);
  }, variant: linux);

  testWidgets('without a key, Delete is refused and says why (I4)', (t) async {
    await pump(t);
    codes.dispose();
    codes = CodesService(db: db, storage: SafeStorage.none(), settings: () => const Settings(),
        writeText: (_) async {}, readText: () async => null);
    k.dispose();
    k = CodesController(codes: codes, model: model, settings: () => const Settings(), pasteText: (_, _) {});
    await t.pumpWidget(MaterialApp(theme: clippyTheme(ClippyColors.oled()), home: Scaffold(body: ManageView(controller: k))));
    await t.pump();
    await key(t, LogicalKeyboardKey.delete);
    await key(t, LogicalKeyboardKey.delete);
    expect(db.otpCount(), 3);
    expect(find.textContaining('Codes can’t be deleted until then.'), findsOneWidget);
  }, variant: linux);

  testWidgets('opened from Settings, Esc goes back to Settings (P09-37)', (t) async {
    await pump(t);
    model.openCodesScreen(PanelScreen.codesManage, fromSettings: true);
    await t.pump();
    await key(t, LogicalKeyboardKey.escape);
    expect(model.view, PanelScreen.settings);
  }, variant: linux);
}
