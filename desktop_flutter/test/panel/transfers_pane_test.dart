import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/data/settings.dart';
import 'package:clippy_desktop/data/settings_store.dart';
import 'package:clippy_desktop/panel/panel_model.dart';
import 'package:clippy_desktop/panel/panel_view.dart';
import 'package:clippy_desktop/panel/strip.dart';
import 'package:clippy_desktop/panel/transfers_pane.dart';
import 'package:clippy_desktop/sync/sync_service.dart';
import 'package:clippy_desktop/sync/transfers.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../sync/support.dart';

void main() {
  late Directory tmp;
  late ClippyDb db;
  late PanelModel model;
  late SettingsStore store;
  late SyncService svc;
  final linux = TargetPlatformVariant.only(TargetPlatform.linux);
  var hidden = 0;
  final cancelled = <String>[];

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-pane-');
    db = ClippyDb.open('${tmp.path}/c.db');
    model = PanelModel(db: db, toastFor: const Duration(seconds: 30));
    store = SettingsStore(db);
    svc = SyncService(db: db, settings: () => const Settings(), version: '0.5.0', advertiser: NoAds.new);
    hidden = 0;
    cancelled.clear();
    for (var i = 0; i < 3; i++) {
      db.insertClip(type: ContentType.text, content: utf8.encode('clip $i'), mime: 'text/plain', preview: 'clip $i', nowMs: i + 1);
    }
  });
  tearDown(() {
    svc.dispose();
    model.dispose();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  Transfers tr() => svc.transfers;

  Future<void> pump(WidgetTester tester, {Size size = const Size(1920, 420), String? docked}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    model.refresh();
    await tester.pumpWidget(MaterialApp(
      theme: clippyTheme(ClippyColors.oled()),
      home: Scaffold(
        body: PanelView(model: model, db: db, controller: ScrollController(), panelChord: '', settings: store, sync: svc,
            docked: docked == null ? null : () => docked,
            on: PanelCallbacks(
              paste: (_, _) {},
              hide: () => hidden++,
              transferRows: () => [for (final r in tr().rows) (id: r.id, name: r.name, failed: r.status == TransferStatus.failed)],
              cancelTransfer: cancelled.add,
            )),
      ),
    ));
    await tester.pump();
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 31));
  }

  testWidgets('the header, a running row, a failed row with Retry, a done row', (tester) async {
    tr().debugShow(Transfer.forTest('a', name: 'shot.png', size: 9856614, moved: 6396313, eta: const Duration(seconds: 3)));
    tr().debugShow(Transfer.forTest('b', name: 'b.png'));
    tr().debugShow(Transfer.forTest('c', name: 'c.png', status: TransferStatus.waiting));
    tr().debugShow(Transfer.forTest('d', name: 'd.pdf', status: TransferStatus.failed, failure: "Pixel 8 didn't answer"));
    tr().debugShow(Transfer.forTest('e', name: 'e.png', size: 9856614, status: TransferStatus.done));
    await pump(tester);
    expect(find.text('2 of 4 slots in use · 1 waiting'), findsOneWidget);
    expect(find.text('6.1 of 9.4 MB · 3 s left'), findsOneWidget);
    final bar = tester.widget<LinearProgressIndicator>(
        find.descendant(of: find.byKey(const ValueKey('transfer-a')), matching: find.byType(LinearProgressIndicator)));
    expect(bar.value, closeTo(6396313 / 9856614, 0.001));
    expect(find.text('to Pixel 8'), findsWidgets);
    expect(find.text("Pixel 8 didn't answer · to Pixel 8"), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('transfer-d')), matching: find.text('Retry')), findsOneWidget);
    expect(find.text('Sent · 9.4 MB'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('transfer-x-b')), kind: PointerDeviceKind.mouse);
    await tester.pump();
    expect(tr().byId('b'), isNull);
    await finish(tester);
  }, variant: linux);

  testWidgets('it shows beside the list only: not empty, not in Settings; the strip gets the rest', (tester) async {
    await pump(tester);
    expect(find.byType(TransfersPane), findsNothing);
    tr().debugShow(Transfer.forTest('a'));
    await tester.pump();
    expect(find.byType(TransfersPane), findsOneWidget);
    expect(tester.widget<Strip>(find.byType(Strip)).panelWidth, 1920 - 460);
    model.openSettings();
    await tester.pump();
    expect(find.byType(TransfersPane), findsNothing);
    model.closeSettings();
    await tester.pump();
    model.showToast('Sent to Pixel 8');
    await tester.pump();
    final pane = tester.getRect(find.byType(TransfersPane));
    final toast = tester.getRect(find.text('Sent to Pixel 8'));
    expect(pane.overlaps(toast), false);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect((hidden, tr().byId('a')?.status), (1, TransferStatus.running)); // Esc hides, never cancels
    await finish(tester);
  }, variant: linux);

  testWidgets('docked: the rows stack above the footer', (tester) async {
    tr().debugShow(Transfer.forTest('a', name: 'a.png'));
    await pump(tester, size: const Size(420, 1000), docked: 'right');
    final pane = tester.getRect(find.byType(TransfersPane));
    expect(pane.width, 420);
    expect(find.text('Transfers'), findsNothing); // no header in the column
    // Twenty at once: four show, the rest scroll; the toast stays on screen (M5 review M5).
    for (var i = 0; i < 20; i++) {
      tr().debugShow(Transfer.forTest('m$i', name: 'm$i.png'));
    }
    model.showToast('Sent 20 of 20 to Pixel 8');
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(tester.getRect(find.byType(TransfersPane)).height, lessThanOrEqualTo(TransfersPane.rowHeight * 4 + 13));
    final toast = tester.getRect(find.text('Sent 20 of 20 to Pixel 8'));
    expect(toast.top, greaterThan(0));
    expect(toast.bottom, lessThan(tester.getRect(find.byType(TransfersPane)).top));
    await finish(tester);
  }, variant: linux);

  testWidgets('Ctrl K "Cancel sending X" cancels it', (tester) async {
    tr().debugShow(Transfer.forTest('a', name: 'shot.png'));
    await pump(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    await tester.tap(find.text('Cancel sending shot.png'), kind: PointerDeviceKind.mouse);
    await tester.pump();
    expect(cancelled, ['a']);
    await finish(tester);
  }, variant: linux);
}
