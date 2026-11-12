import 'dart:io';

import 'package:clippy_desktop/codes/codes_controller.dart';
import 'package:clippy_desktop/codes/codes_service.dart';
import 'package:clippy_desktop/codes/otp.dart';
import 'package:clippy_desktop/codes/safe_storage.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/data/settings.dart';
import 'package:clippy_desktop/data/settings_store.dart';
import 'package:clippy_desktop/panel/panel_model.dart';
import 'package:clippy_desktop/panel/panel_view.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'shots.dart';

/// Codes in the bottom strip, where they're used: the tab with more codes
/// than fit, adding, importing, managing, and Settings → Codes (for review;
/// the column has its own in column_shots_test).
void main() {
  setUpAll(loadSystemFonts);

  late Directory tmp;
  late ClippyDb db;
  late PanelModel model;
  late SettingsStore store;
  late CodesService codes;
  late CodesController k;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-codes-shots-');
    db = ClippyDb.open('${tmp.path}/c.db');
    model = PanelModel(db: db, hasCodes: true, now: () => shotNow);
    store = SettingsStore(db);
    codes = CodesService(db: db, storage: SafeStorage.withPassword('pw'), settings: () => const Settings(),
        writeText: (_) async {}, readText: () async => null, nowMs: () => 59000);
    k = CodesController(codes: codes, model: model, settings: () => const Settings(),
        screenSharing: ValueNotifier(false), pasteText: (_, _) {}, focusedAppName: () => 'Firefox',
        downloads: '${tmp.path}/Downloads', nowMs: () => 59000);
    Directory('${tmp.path}/Downloads').createSync();
    File('${tmp.path}/Downloads/ente-auth-codes-2026-11-07.txt').writeAsStringSync('');
    for (final (issuer, account, kind, digits) in [
      ('GitHub', 'parth181195', OtpKind.totp, 6),
      ('Google', 'parth@example.com', OtpKind.totp, 6),
      ('Cloudflare', 'ops', OtpKind.totp, 6),
      ('Amazon Web Services', 'root-account-for-the-production-organisation', OtpKind.totp, 6),
      ('Steam', 'gamer', OtpKind.steam, 5),
      ('Bank', 'savings', OtpKind.hotp, 8),
      ('Microsoft', 'parth@outlook.example', OtpKind.totp, 6),
      ('Discord', 'parth', OtpKind.totp, 6),
      ('npm', 'parth', OtpKind.totp, 6),
      ('DigitalOcean', 'team', OtpKind.totp, 6),
    ]) {
      codes.add(CodeInput(issuer: issuer, account: account, secret: 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ', kind: kind,
          algorithm: OtpAlgorithm.sha1, digits: digits, period: 30));
    }
  });
  tearDown(() {
    k.dispose();
    codes.dispose();
    model.dispose();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  Future<void> decode(WidgetTester t) async {
    for (var i = 0; i < 6; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
      await t.pump();
    }
  }

  Widget panel() => MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: clippyTheme(ClippyColors.oled()),
        home: Scaffold(
          body: PanelView(model: model, db: db, controller: ScrollController(), panelChord: 'Ctrl+Alt+Shift+V',
              pasteLastChord: 'Ctrl+Alt+V', settings: store, codes: k,
              on: PanelCallbacks(paste: (_, _) {}, hide: () {}, settings: () {})),
        ),
      );

  for (final width in [1920.0, 2560.0]) {
    for (final (name, open) in [
      ('codes', (PanelModel m) => m.setTab(PanelTab.codes)),
      ('codes-add', (PanelModel m) => m.openCodesScreen(PanelScreen.codesAdd)),
      ('codes-import', (PanelModel m) => m.openCodesScreen(PanelScreen.codesImport)),
      ('codes-manage', (PanelModel m) => m.openCodesScreen(PanelScreen.codesManage)),
    ]) {
      testWidgets('strip-$name-${width.toInt()}', (t) async {
        await t.runAsync(() => store.update((s) => s.copyWith(theme: 'oled')));
        model.refresh();
        open(model);
        await shoot(t, panel(), Size(width, 380), 'strip-$name-${width.toInt()}', settle: () => decode(t));
      }, skip: shotsSkip != null);
    }
  }

  testWidgets('strip-settings-codes', (t) async {
    await t.runAsync(() => store.update((s) => s.copyWith(theme: 'oled', uiSettingsSection: 'codes')));
    model.refresh();
    model.openSettings();
    await shoot(t, panel(), const Size(1920, 380), 'strip-settings-codes', settle: () => decode(t));
  }, skip: shotsSkip != null);
}
