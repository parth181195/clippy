import 'dart:io';

import 'package:clippy_desktop/codes/codes_controller.dart';
import 'package:clippy_desktop/codes/codes_service.dart';
import 'package:clippy_desktop/codes/import_view.dart';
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

const plain = 'otpauth://totp/Proton:me?secret=JBSWY3DPEHPK3PXP&issuer=Proton\n'
    'otpauth://totp/GitHub:octocat?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&issuer=GitHub\n'
    'otpauth://totp/Old:x?secret=MZXW6YTBOI&issuer=Old&codeDisplay=%7B%22trashed%22%3Atrue%7D\n';

void main() {
  late Directory tmp;
  late ClippyDb db;
  late PanelModel model;
  late CodesService codes;
  late CodesController k;
  String? clip; // what Clippy's clipboard read returns
  final linux = TargetPlatformVariant.only(TargetPlatform.linux);

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-import-');
    db = ClippyDb.open('${tmp.path}/c.db');
    model = PanelModel(db: db, hasCodes: true);
    codes = CodesService(db: db, storage: SafeStorage.withPassword('pw'), settings: () => const Settings(),
        writeText: (_) async {}, readText: () async => clip);
    k = CodesController(codes: codes, model: model, settings: () => const Settings(), pasteText: (_, _) {});
    Directory('${tmp.path}/Downloads').createSync();
  });
  tearDown(() {
    k.dispose();
    codes.dispose();
    model.dispose();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  Future<void> pump(WidgetTester t, {Size size = const Size(1920, 380)}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    model.openCodesScreen(PanelScreen.codesImport);
    await t.pumpWidget(MaterialApp(
      theme: clippyTheme(ClippyColors.oled()),
      home: Scaffold(body: ImportView(controller: k, downloads: '${tmp.path}/Downloads')),
    ));
    await t.pump();
    await t.pump();
  }

  Finder field(String key) => find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(EditableText));

  Future<void> open(WidgetTester t, String path) async {
    await t.enterText(field('import-path'), path);
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump();
  }

  testWidgets('a plain export: review with counts, import, done, delete the file (P09-30, P09-31, P09-33)', (t) async {
    final f = File('${tmp.path}/Downloads/ente-codes.txt')..writeAsStringSync(plain);
    final other = File('${tmp.path}/Downloads/keep.txt')..writeAsStringSync('keep');
    codes.add(const CodeInput(issuer: 'proton', account: 'ME', secret: 'JBSWY3DPEHPK3PXP', kind: OtpKind.totp,
        algorithm: OtpAlgorithm.sha1, digits: 6, period: 30));
    await pump(t);
    await t.tap(find.byKey(const ValueKey('recent-ente-codes.txt')), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(find.text('2 codes · 1 in Ente’s trash skipped · 1 already in Clippy'), findsOneWidget);
    expect(find.text('Import 1 code'), findsOneWidget); // the duplicate is off
    await t.tap(find.text('Import 1 code'), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(find.text('1 code imported'), findsOneWidget);
    expect(codes.list().map((c) => c.issuer), containsAll(['proton', 'GitHub']));
    await t.tap(find.text('Delete export file'), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect((f.existsSync(), other.existsSync()), (false, true));
  }, variant: linux);

  testWidgets('an encrypted export: unlock, a wrong password says so, the right one reviews (P09-29)', (t) async {
    await pump(t);
    await open(t, '${Directory.current.path}/test/codes/fixtures/ente-encrypted.json');
    expect(find.byKey(const ValueKey('import-password')), findsOneWidget);
    await t.enterText(field('import-password'), 'nope');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.runAsync(() => Future<void>.delayed(const Duration(seconds: 3)));
    await t.pump();
    expect(find.text('Wrong password: the export couldn’t be decrypted.'), findsOneWidget);
    await t.enterText(field('import-password'), 'correct horse');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.runAsync(() => Future<void>.delayed(const Duration(seconds: 3)));
    await t.pump();
    expect(find.text('2 codes · 1 in Ente’s trash skipped · 1 unreadable skipped'), findsOneWidget);
  }, variant: linux);

  testWidgets('a share link is explained; other files are refused (P09-27, P09-28)', (t) async {
    File('${tmp.path}/big.txt').writeAsBytesSync(List.filled(4 * 1024 * 1024 + 1, 0x41));
    File('${tmp.path}/codes.csv').writeAsStringSync(plain);
    await pump(t);
    await open(t, 'https://auth.ente.io/share?data=abc#key otpauth');
    expect(find.textContaining('This doesn’t look like an Ente Auth export.'), findsNothing);
    await open(t, 'see https://auth.ente.io/share?data=abc#key');
    expect(find.textContaining('Share links carry only temporary codes'), findsOneWidget);
    await open(t, '${tmp.path}/big.txt');
    expect(find.text('That file is over 4 MB, too big for an Ente Auth export.'), findsOneWidget);
    await open(t, '${tmp.path}/codes.csv');
    expect(find.text('Choose the .txt or .json file Ente Auth exported.'), findsOneWidget);
  }, variant: linux);

  testWidgets('Esc steps back: review → choose → out (P09-34)', (t) async {
    File('${tmp.path}/Downloads/ente-codes.txt').writeAsStringSync(plain);
    await pump(t);
    await t.tap(find.byKey(const ValueKey('recent-ente-codes.txt')), kind: PointerDeviceKind.mouse);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    expect(find.byKey(const ValueKey('import-path')), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    expect(model.view, PanelScreen.list);
  }, variant: linux);

  // Final review (M4), I2: the one-line field joined a pasted export's lines.
  testWidgets('Ctrl V pastes an export with its lines', (t) async {
    clip = plain;
    await pump(t);
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyV);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
    await t.pump();
    expect(find.text('2 codes · 1 in Ente’s trash skipped'), findsOneWidget);
  }, variant: linux);

  // I5: the docked column is 420 wide.
  testWidgets('every step fits the docked column', (t) async {
    File('${tmp.path}/Downloads/ente-codes.txt').writeAsStringSync(plain);
    await pump(t, size: const Size(420, 900));
    expect(find.text('Import from Ente Auth · 1 of 4 · Choose export'), findsOneWidget);
    await open(t, '${Directory.current.path}/test/codes/fixtures/ente-encrypted.json');
    expect(find.text('Import from Ente Auth · 2 of 4 · Unlock'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    await t.tap(find.byKey(const ValueKey('recent-ente-codes.txt')), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(find.text('Import 2 codes'), findsOneWidget);
    await t.tap(find.text('Import 2 codes'), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(find.text('2 codes imported'), findsOneWidget);
  }, variant: linux);
}
