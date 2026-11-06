import 'dart:async';
import 'dart:io';

import 'package:clippy_desktop/codes/codes_controller.dart';
import 'package:clippy_desktop/codes/codes_service.dart';
import 'package:clippy_desktop/codes/codes_view.dart';
import 'package:clippy_desktop/codes/otp.dart';
import 'package:clippy_desktop/codes/safe_storage.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/data/settings.dart';
import 'package:clippy_desktop/panel/panel_model.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// Final review (M4), I4: a keyring locked at start meant "Needs re-import" on
// every good code for the whole session.
void main() {
  testWidgets('a locked keyring: cards say so, and opening Codes asks again with its dialog', (t) async {
    final tmp = Directory.systemTemp.createTempSync('clippy-locked-');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final db = ClippyDb.open('${tmp.path}/c.db');
    addTearDown(db.close);
    CodesService service(SafeStorage s, {Future<SafeStorage> Function({bool interactive})? reopen}) => CodesService(
        db: db, storage: s, settings: () => const Settings(), writeText: (_) async {}, readText: () async => null, reopen: reopen);
    final first = service(SafeStorage.withPassword('pw'));
    first.add(const CodeInput(issuer: 'Acme', account: 'me', secret: 'JBSWY3DPEHPK3PXP', kind: OtpKind.totp,
        algorithm: OtpAlgorithm.sha1, digits: 6, period: 30));
    first.dispose();

    final asked = <bool>[];
    final unlocked = Completer<SafeStorage>();
    final codes = service(SafeStorage.none(locked: true), reopen: ({bool interactive = false}) {
      asked.add(interactive);
      return unlocked.future;
    });
    addTearDown(codes.dispose);
    final model = PanelModel(db: db, hasCodes: true)..setTab(PanelTab.codes);
    addTearDown(model.dispose);
    final k = CodesController(codes: codes, model: model, settings: () => const Settings(), pasteText: (_, _) {});
    addTearDown(k.dispose);
    t.view.physicalSize = const Size(1920, 380);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(theme: clippyTheme(ClippyColors.oled()), home: Scaffold(body: CodesView(controller: k))));
    await t.pump();
    expect(find.text('Keyring locked'), findsOneWidget);
    expect(find.text('Needs re-import'), findsNothing);
    expect(asked, [true]);
    expect(codes.keyringProblem, 'Keyring locked: unlock it, then reopen Codes.');

    unlocked.complete(SafeStorage.withPassword('pw'));
    await t.pump();
    await t.pump();
    expect(find.text('Keyring locked'), findsNothing);
    expect(find.byKey(const ValueKey('code-digits')), findsOneWidget);
    await t.pumpWidget(const SizedBox()); // stop the 1 s tick
  });
}
