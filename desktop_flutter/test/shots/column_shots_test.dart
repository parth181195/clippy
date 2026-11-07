import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/actions/run_action.dart';
import 'package:clippy_desktop/app/incognito.dart';
import 'package:clippy_desktop/codes/codes_controller.dart';
import 'package:clippy_desktop/codes/codes_service.dart';
import 'package:clippy_desktop/codes/otp.dart';
import 'package:clippy_desktop/codes/safe_storage.dart';
import 'package:clippy_desktop/data/settings.dart';
import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/data/settings_store.dart';
import 'package:clippy_desktop/panel/panel_model.dart';
import 'package:clippy_desktop/panel/panel_view.dart';
import 'package:clippy_desktop/sync/delivery.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'shots.dart';

/// The docked column (V1, 420 wide) with each surface open: the design draws
/// only its list (X caveat 43), so these are for review.
void main() {
  setUpAll(loadSystemFonts);

  late Directory tmp;
  late ClippyDb db;
  late PanelModel model;
  late SettingsStore store;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-column-shots-');
    db = ClippyDb.open('${tmp.path}/c.db');
    model = PanelModel(db: db, now: () => shotNow);
    store = SettingsStore(db);
  });
  tearDown(() {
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

  Future<void> docked(WidgetTester t, {String section = 'general'}) =>
      t.runAsync(() => store.update((s) => s.copyWith(panelPosition: 'left', theme: 'oled', uiSettingsSection: section)));

  Widget panel({bool tips = false, CodesController? codes, Incognito? incognito}) => MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: clippyTheme(ClippyColors.oled()),
        home: Scaffold(
          body: PanelView(
            model: model,
            db: db,
            controller: ScrollController(),
            panelChord: 'Ctrl+Alt+Shift+V',
            pasteLastChord: 'Ctrl+Alt+V',
            showTips: tips,
            settings: store,
            codes: codes,
            incognito: incognito,
            on: PanelCallbacks(paste: (_, _) {}, hide: () {}, open: (_) {}, copyOnly: (_) {}, incognito: () {},
                settings: () {}, send: (_, {deviceId}) async => const Sent('Pixel 8'),
                phones: () => const [(deviceId: 'p1', name: 'Pixel 8', connected: true)],
                runAction: (_, _) async => const ActionOk()),
          ),
        ),
      );

  const size = Size(420, 1000);

  testWidgets('column-palette', (t) async {
    seedShotHistory(db);
    db.insertAction(type: ContentType.link, label: 'Open in Firefox', command: 'firefox');
    await docked(t);
    model.refresh();
    model.openOverlay(Palette(clipId: model.selectedId));
    await shoot(t, panel(), size, 'column-palette', settle: () => decode(t));
  }, skip: shotsSkip != null);

  testWidgets('column-sheet', (t) async {
    seedShotHistory(db);
    await docked(t);
    model.refresh();
    model.openOverlay(const Sheet());
    await shoot(t, panel(), size, 'column-sheet', settle: () => decode(t));
  }, skip: shotsSkip != null);

  testWidgets('column-edit', (t) async {
    seedShotHistory(db);
    await docked(t);
    model.refresh();
    model.startEdit(model.clips.firstWhere((c) => c.sourceApp == 'com.slack.Slack' && c.type == ContentType.text).id);
    await shoot(t, panel(), size, 'column-edit', settle: () async {
      await t.pump(const Duration(milliseconds: 5));
      await decode(t);
    });
  }, skip: shotsSkip != null);

  testWidgets('column-first-run', (t) async {
    await docked(t);
    model.refresh();
    await shoot(t, panel(), size, 'column-first-run', settle: () => decode(t));
  }, skip: shotsSkip != null);

  testWidgets('column-no-results', (t) async {
    seedShotHistory(db);
    await docked(t);
    model.setType(ContentType.link);
    model.setQuery('zzqxjv');
    await shoot(t, panel(), size, 'column-no-results', settle: () async {
      await t.enterText(find.byType(EditableText), 'zzqxjv');
      await decode(t);
    });
  }, skip: shotsSkip != null);

  testWidgets('column-empty-filter', (t) async {
    db.insertClip(type: ContentType.text, content: utf8.encode('x'), mime: 'text/plain', preview: 'x', nowMs: 1);
    await docked(t);
    model.setTab(PanelTab.favourites);
    await shoot(t, panel(), size, 'column-empty-filter', settle: () => decode(t));
  }, skip: shotsSkip != null);

  testWidgets('column-tip', (t) async {
    seedShotHistory(db);
    db.setSetting('ui_tip_step', '0');
    await docked(t);
    model.refresh();
    await shoot(t, panel(tips: true), size, 'column-tip', settle: () => decode(t));
  }, skip: shotsSkip != null);

  testWidgets('column-colour', (t) async {
    final id = db.insertClip(type: ContentType.color, content: utf8.encode('#E95678'), mime: 'text/plain',
        preview: '#E95678', sourceApp: 'com.figma.Desktop', nowMs: DateTime(2026, 11, 6, 17, 26).millisecondsSinceEpoch).id;
    await docked(t);
    model.refresh();
    model.openColour(id);
    await shoot(t, panel(), size, 'column-colour', settle: () => decode(t));
  }, skip: shotsSkip != null);

  testWidgets('column-menu', (t) async {
    seedShotHistory(db);
    await docked(t);
    model.refresh();
    model.openOverlay(ContextMenu(clipId: model.clips[3].id, at: const Offset(200, 300)));
    await shoot(t, panel(), size, 'column-menu', settle: () => decode(t));
  }, skip: shotsSkip != null);

  testWidgets('column-type-menu', (t) async {
    seedShotHistory(db);
    await docked(t);
    model.refresh();
    model.openOverlay(const TypeMenu());
    await shoot(t, panel(), size, 'column-type-menu', settle: () => decode(t));
  }, skip: shotsSkip != null);

  testWidgets('column-tokens', (t) async {
    seedShotHistory(db);
    await docked(t);
    model.setType(ContentType.link);
    model.setQuery('git');
    await shoot(t, panel(), size, 'column-tokens', settle: () async {
      await t.enterText(find.byType(EditableText), 'git');
      await decode(t);
    });
  }, skip: shotsSkip != null);

  testWidgets('column-incognito', (t) async {
    seedShotHistory(db);
    await docked(t);
    final incognito = Incognito(autoOff: () => const Duration(minutes: 5), now: () => DateTime(2026, 11, 6, 18));
    incognito.toggle();
    model.refresh();
    await shoot(t, panel(incognito: incognito), size, 'column-incognito', settle: () => decode(t));
    incognito.resume();
  }, skip: shotsSkip != null);

  testWidgets('column-multi', (t) async {
    seedShotHistory(db);
    await docked(t);
    model.refresh();
    for (final i in [2, 5, 6]) {
      model.toggleChosen(model.clips[i].id);
    }
    await shoot(t, panel(), size, 'column-multi', settle: () => decode(t));
  }, skip: shotsSkip != null);

  for (final section in ['general', 'layout', 'shortcuts', 'actions']) {
    testWidgets('column-settings-$section', (t) async {
      seedShotHistory(db);
      await docked(t, section: section);
      model.refresh();
      model.openSettings();
      await shoot(t, panel(), size, 'column-settings-$section', settle: () => decode(t));
    }, skip: shotsSkip != null);
  }

  group('codes', () {
    late CodesService codes;
    late CodesController k;
    setUp(() {
      model.dispose();
      model = PanelModel(db: db, hasCodes: true, now: () => shotNow);
      codes = CodesService(db: db, storage: SafeStorage.withPassword('pw'), settings: () => const Settings(),
          writeText: (_) async {}, readText: () async => null, nowMs: () => 59000);
      k = CodesController(codes: codes, model: model, settings: () => const Settings(), screenSharing: ValueNotifier(false),
          pasteText: (_, _) {}, focusedAppName: () => 'Firefox', downloads: '${tmp.path}/Downloads', nowMs: () => 59000);
      Directory('${tmp.path}/Downloads').createSync();
      File('${tmp.path}/Downloads/ente-auth-codes-2026-11-07.txt').writeAsStringSync('');
      for (final (issuer, account) in [('GitHub', 'parth181195'), ('Google', 'parth@example.com'), ('Cloudflare', 'ops')]) {
        codes.add(CodeInput(issuer: issuer, account: account, secret: 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ',
            kind: OtpKind.totp, algorithm: OtpAlgorithm.sha1, digits: 6, period: 30));
      }
    });
    tearDown(() {
      k.dispose();
      codes.dispose();
    });
    for (final (name, open) in [
      ('column-codes', (PanelModel m) => m.setTab(PanelTab.codes)),
      ('column-codes-add', (PanelModel m) => m.openCodesScreen(PanelScreen.codesAdd)),
      ('column-codes-import', (PanelModel m) => m.openCodesScreen(PanelScreen.codesImport)),
      ('column-codes-manage', (PanelModel m) => m.openCodesScreen(PanelScreen.codesManage)),
    ]) {
      testWidgets(name, (t) async {
        await docked(t);
        model.refresh();
        open(model);
        await shoot(t, panel(codes: k), size, name, settle: () => decode(t));
      }, skip: shotsSkip != null);
    }
  });
}
