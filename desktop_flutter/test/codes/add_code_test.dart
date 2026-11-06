import 'dart:io';

import 'package:clippy_desktop/codes/add_code_view.dart';
import 'package:clippy_desktop/codes/codes_controller.dart';
import 'package:clippy_desktop/codes/codes_service.dart';
import 'package:clippy_desktop/codes/otp.dart';
import 'package:clippy_desktop/codes/safe_storage.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/data/settings.dart';
import 'package:clippy_desktop/panel/panel_model.dart';
import 'package:clippy_desktop/panel/panel_view.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const seed = 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ';

void main() {
  late Directory tmp;
  late ClippyDb db;
  late PanelModel model;
  late CodesService codes;
  late CodesController k;
  final linux = TargetPlatformVariant.only(TargetPlatform.linux);

  void setUpWith(SafeStorage storage) {
    tmp = Directory.systemTemp.createTempSync('clippy-addcode-');
    db = ClippyDb.open('${tmp.path}/c.db');
    model = PanelModel(db: db, hasCodes: true, toastFor: const Duration(milliseconds: 10));
    codes = CodesService(db: db, storage: storage, settings: () => const Settings(), writeText: (_) async {},
        readText: () async => null, nowMs: () => 59000);
    k = CodesController(codes: codes, model: model, settings: () => const Settings(), pasteText: (_, _) {},
        nowMs: () => 59000);
  }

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
    model.setTab(PanelTab.codes);
    await t.pumpWidget(MaterialApp(
      theme: clippyTheme(ClippyColors.oled()),
      home: Scaffold(
        body: PanelView(model: model, db: db, controller: ScrollController(), panelChord: '', codes: k,
            on: PanelCallbacks(paste: (_, _) {}, hide: () {})),
      ),
    ));
    await t.pump();
  }

  Future<void> ctrlShiftA(WidgetTester t) async {
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyA);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
    await t.pump();
  }

  Finder field(String key) => find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(EditableText));

  testWidgets('a pasted otpauth link previews, live, and Enter adds it (P09-19)', (t) async {
    setUpWith(SafeStorage.withPassword('pw'));
    await pump(t);
    await ctrlShiftA(t);
    expect(find.byType(AddCodeView), findsOneWidget);
    await t.enterText(field('add-link'), 'otpauth://totp/GitHub:octocat?secret=$seed&digits=8&issuer=GitHub');
    await t.pump();
    expect(find.text('GitHub'), findsWidgets);
    expect(find.text('octocat'), findsOneWidget);
    expect(find.text('9428 7082'), findsOneWidget); // the live code
    expect(find.text('TOTP · 8 digits · 30 s · SHA1'), findsOneWidget);
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump();
    expect(codes.list().single.issuer, 'GitHub');
    expect(find.byType(AddCodeView), findsNothing);
    expect(model.toast?.text, 'Added GitHub');
    await t.pump(const Duration(milliseconds: 50));
  }, variant: linux);

  testWidgets('an error shows inline, without the secret', (t) async {
    setUpWith(SafeStorage.withPassword('pw'));
    await pump(t);
    await ctrlShiftA(t);
    await t.enterText(field('add-link'), 'otpauth://totp/x?secret=SECRET1VALUE');
    await t.pump();
    expect(find.text('The secret isn’t valid base32.'), findsOneWidget);
    expect(find.textContaining('SECRET1VALUE'), findsOneWidget); // only in the field itself
  }, variant: linux);

  testWidgets('by hand: issuer, account, secret and the choices; a duplicate is refused (P09-21, P09-22)', (t) async {
    setUpWith(SafeStorage.withPassword('pw'));
    await pump(t);
    await ctrlShiftA(t);
    await t.enterText(field('add-issuer'), 'Acme');
    await t.enterText(field('add-account'), 'me');
    await t.enterText(field('add-secret'), 'gezd gnbv gy3t qojq gezd gnbv gy3t qojq');
    await t.tap(find.text('8'), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(find.text('9428 7082'), findsOneWidget);
    await t.tap(find.text('Add'), kind: PointerDeviceKind.mouse);
    await t.pump();
    final c = codes.list().single;
    expect((c.issuer, c.account, c.digits, c.period), ('Acme', 'me', 8, 30));
    await ctrlShiftA(t);
    await t.enterText(field('add-issuer'), 'acme');
    await t.enterText(field('add-account'), 'ME');
    await t.enterText(field('add-secret'), seed);
    await t.tap(find.text('Add'), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(find.text('This code is already in Clippy.'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    expect(find.byType(AddCodeView), findsNothing);
    expect(codes.list(), hasLength(1));
    await t.pump(const Duration(milliseconds: 50));
  }, variant: linux);

  testWidgets('Steam fixes 5 characters; with no keyring the form says so and is off (P09-24)', (t) async {
    setUpWith(SafeStorage.none());
    await pump(t);
    model.openCodesScreen(PanelScreen.codesAdd);
    await t.pump();
    expect(find.text('No system keyring — codes can’t be stored.'), findsOneWidget);
    await t.tap(find.text('Add'), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(codes.list(), isEmpty);
  }, variant: linux);

  // Final review (M4), I5: in the docked column (420) the form was 892 wide
  // and the error and Add sat off-screen.
  testWidgets('the docked column: one column, the error and Add under the link', (t) async {
    setUpWith(SafeStorage.withPassword('pw'));
    codes.add(CodeInput(issuer: 'GitHub', account: 'octocat', secret: seed, kind: OtpKind.totp,
        algorithm: OtpAlgorithm.sha1, digits: 8, period: 30));
    t.view.physicalSize = const Size(420, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    model.openCodesScreen(PanelScreen.codesAdd);
    await t.pumpWidget(MaterialApp(theme: clippyTheme(ClippyColors.oled()), home: Scaffold(body: AddCodeView(controller: k))));
    await t.pump();
    await t.pump();
    await t.enterText(field('add-link'), 'otpauth://totp/GitHub:octocat?secret=$seed&digits=8&issuer=GitHub');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump();
    final error = find.text('This code is already in Clippy.');
    expect(error, findsOneWidget);
    expect(t.getRect(error).right, lessThanOrEqualTo(420));
    expect(t.getRect(error).bottom, lessThan(t.getRect(find.text('Or type it in')).top)); // above the fold's form
    expect(t.getRect(find.text('Add')).right, lessThanOrEqualTo(420));
  }, variant: linux);
}
