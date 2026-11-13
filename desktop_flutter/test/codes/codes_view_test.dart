import 'dart:io';

import 'package:clippy_desktop/codes/code_card.dart';
import 'package:clippy_desktop/codes/codes_controller.dart';
import 'package:clippy_desktop/codes/codes_service.dart';
import 'package:clippy_desktop/codes/otp.dart';
import 'package:clippy_desktop/codes/safe_storage.dart';
import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/data/settings.dart';
import 'package:clippy_desktop/panel/panel_model.dart';
import 'package:clippy_desktop/panel/panel_view.dart';
import 'package:clippy_desktop/paste/paste_service.dart';
import 'package:clippy_desktop/ui/primitives.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const seed = 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ'; // RFC 6238's SHA1 seed

void main() {
  late Directory tmp;
  late ClippyDb db;
  late PanelModel model;
  late CodesService codes;
  late CodesController k;
  final sharing = ValueNotifier(false);
  final pasted = <(String, PasteMode)>[];
  final clipboard = <String>[];
  var settings = const Settings();
  var clock = 59000; // RFC 6238: SHA1, 8 digits → 94287082 at T=59
  final linux = TargetPlatformVariant.only(TargetPlatform.linux);

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-codesview-');
    db = ClippyDb.open('${tmp.path}/c.db');
    settings = const Settings();
    sharing.value = false;
    pasted.clear();
    clipboard.clear();
    clock = 59000;
    model = PanelModel(db: db, hasCodes: true, toastFor: const Duration(milliseconds: 10));
    codes = CodesService(db: db, storage: SafeStorage.withPassword('pw'), settings: () => settings,
        writeText: (t) async => clipboard.add(t), readText: () async => clipboard.lastOrNull, nowMs: () => clock);
    k = CodesController(codes: codes, model: model, settings: () => settings, screenSharing: sharing,
        pasteText: (t, mode) => pasted.add((t, mode)), focusedAppName: () => 'Firefox', nowMs: () => clock);
  });
  tearDown(() {
    k.dispose();
    codes.dispose();
    model.dispose();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  void add(String issuer, {String account = 'me', OtpKind kind = OtpKind.totp, int digits = 8, String s = seed}) =>
      codes.add(CodeInput(issuer: issuer, account: account, secret: s, kind: kind, algorithm: OtpAlgorithm.sha1,
          digits: digits, period: 30));

  Future<void> pump(WidgetTester t) async {
    t.view.physicalSize = const Size(1920, 380);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    model.refresh();
    await t.pumpWidget(MaterialApp(
      theme: clippyTheme(ClippyColors.oled()),
      home: Scaffold(
        body: PanelView(model: model, db: db, controller: ScrollController(), panelChord: '', codes: k,
            on: PanelCallbacks(paste: (_, _) {}, hide: () {})),
      ),
    ));
    await t.pump();
  }

  Future<void> key(WidgetTester t, LogicalKeyboardKey key, {bool ctrl = false, bool shift = false}) async {
    if (ctrl) await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    if (shift) await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(key);
    if (shift) await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    if (ctrl) await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
  }

  Iterable<String> digits(WidgetTester t) =>
      t.widgetList<Text>(find.byKey(const ValueKey('code-digits'))).map((w) => w.data!);

  testWidgets('the Codes tab, and Alt cycles All → Favourites → Codes (P09-01)', (t) async {
    add('Acme');
    await pump(t);
    await t.tap(find.text('Codes'), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(find.byType(CodeCard), findsOneWidget);
    expect(digits(t), ['9428 7082']);
    model.setTab(PanelTab.favourites);
    model.toggleFavouritesTab();
    expect(model.tab, PanelTab.codes);
    model.toggleFavouritesTab();
    expect(model.tab, PanelTab.all);
    await t.pump(const Duration(seconds: 1));
  }, variant: linux);

  testWidgets('seconds left turn warn in the last 5 s, with the next code (P09-03–P09-05)', (t) async {
    add('Acme');
    model.setTab(PanelTab.codes);
    clock = 50000;
    await pump(t);
    expect(find.text('10s'), findsOneWidget);
    expect(find.textContaining('next '), findsNothing);
    clock = 56000;
    await t.pump(const Duration(seconds: 1));
    expect(find.text('4s'), findsOneWidget);
    expect(find.textContaining('next '), findsOneWidget);
  });

  testWidgets('Enter pastes and says where; Ctrl C copies; neither is a clip (P09-06–P09-08)', (t) async {
    add('Acme');
    model.setTab(PanelTab.codes);
    await pump(t);
    await key(t, LogicalKeyboardKey.enter);
    expect(pasted.single.$1, '94287082');
    expect(find.text('Pasted into Firefox · not saved to history'), findsOneWidget);
    await key(t, LogicalKeyboardKey.keyC, ctrl: true);
    await t.pump();
    expect(clipboard.last, '94287082');
    expect(find.text('Copied · not saved to history'), findsOneWidget);
    expect(db.queryClips(const ClipQuery()), isEmpty);
    await t.pump(const Duration(seconds: 31));
  }, variant: linux);

  testWidgets('a click pastes the code, as Enter does: no Enter after the click (owner, 2026-11-13)', (t) async {
    add('Beta');
    add('Acme', kind: OtpKind.hotp, digits: 6, s: 'GEZDGNBVGY3TQOJQ');
    model.setTab(PanelTab.codes);
    await pump(t);
    await t.tap(find.widgetWithText(CodeCard, 'Acme'), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(k.selected?.issuer, 'Acme');
    expect(pasted, [(codes.codeFor(k.selected!.id, clock), PasteMode.normal)]);
    expect(find.text('Pasted into Firefox · not saved to history'), findsOneWidget);
    // The HOTP card's own Next button advances it and pastes nothing.
    await t.tap(find.widgetWithText(TextBtn, 'Next'), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(find.text('counter #1'), findsOneWidget);
    expect(pasted, hasLength(1));
    // Another card: that one's code.
    await t.tap(find.widgetWithText(CodeCard, 'Beta'), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(pasted.last, ('94287082', PasteMode.normal));
    expect(db.queryClips(const ClipQuery()), isEmpty);
    await t.pump(const Duration(seconds: 31));
  }, variant: linux);

  testWidgets('Ctrl Shift P pins; Ctrl N advances an HOTP (P09-11, P09-12)', (t) async {
    add('Beta');
    add('Acme', kind: OtpKind.hotp, digits: 6, s: 'GEZDGNBVGY3TQOJQ');
    model.setTab(PanelTab.codes);
    await pump(t);
    expect(k.selected?.issuer, 'Beta'); // insertion order
    await key(t, LogicalKeyboardKey.arrowRight);
    expect(k.selected?.issuer, 'Acme');
    expect(find.text('counter #0'), findsOneWidget);
    await key(t, LogicalKeyboardKey.keyN, ctrl: true);
    expect(find.text('counter #1'), findsOneWidget);
    await key(t, LogicalKeyboardKey.keyP, ctrl: true, shift: true);
    expect((codes.list().first.issuer, codes.list().first.pinned), ('Acme', true));
    await t.pump(const Duration(seconds: 1));
  }, variant: linux);

  testWidgets('the search filters issuer, account and tags: "x of y codes"; Esc clears, then leaves (P09-15, P09-16)',
      (t) async {
    add('Acme');
    add('Proton', account: 'work@proton.me', s: 'JBSWY3DPEHPK3PXP');
    model.setTab(PanelTab.codes);
    await pump(t);
    expect(find.text('2 of 2 codes'), findsOneWidget);
    await t.enterText(find.byType(EditableText), 'work');
    await t.pump();
    expect(find.text('1 of 2 codes'), findsOneWidget);
    await key(t, LogicalKeyboardKey.escape);
    expect((model.query, model.tab), ('', PanelTab.codes));
    await key(t, LogicalKeyboardKey.escape);
    expect(model.tab, PanelTab.all);
    await t.pump(const Duration(seconds: 1));
  }, variant: linux);

  testWidgets('masking: the setting, Ctrl M, and screen sharing; the selected card shows (P09-10)', (t) async {
    add('Acme');
    add('Beta', s: 'JBSWY3DPEHPK3PXP');
    model.setTab(PanelTab.codes);
    await pump(t);
    expect(digits(t).where((d) => d.contains('•')), isEmpty);
    await key(t, LogicalKeyboardKey.keyM, ctrl: true);
    expect(digits(t).where((d) => d.contains('•')).length, 1); // all but the selected
    await key(t, LogicalKeyboardKey.keyM, ctrl: true);
    sharing.value = true;
    await t.pump();
    expect(digits(t).where((d) => d.contains('•')).length, 1);
    expect(find.text('Masked: screen sharing'), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
  }, variant: linux);

  testWidgets('no codes: the empty state and the note bar (P09-17, P09-18)', (t) async {
    model.setTab(PanelTab.codes);
    await pump(t);
    expect(find.text('No two-factor codes yet'), findsOneWidget);
    await t.tap(find.text('Add manually'), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(model.view, PanelScreen.codesAdd);
    model.closeCodesScreen();
    await t.pump();
    expect(find.text('Generated on this computer · never saved to history or sent to your phone'), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
  });

  test('grouping', () {
    expect([groupCode('123456'), groupCode('12345678'), groupCode('1234567'), groupCode('VH8YJ')],
        ['123 456', '1234 5678', '1234 567', 'VH8YJ']);
  });

  testWidgets('the vertical wheel scrolls the codes strip sideways, as it does the clips (P03-31)', (t) async {
    for (var i = 0; i < 20; i++) {
      add('Issuer $i');
    }
    model.setTab(PanelTab.codes);
    await pump(t);
    final list = find.ancestor(of: find.byType(CodeCard).first, matching: find.byType(Scrollable)).first;
    t.binding.handlePointerEvent(PointerScrollEvent(position: t.getCenter(find.byType(CodeCard).first),
        scrollDelta: const Offset(0, 100)));
    await t.pump();
    expect(t.state<ScrollableState>(list).position.pixels, 200);
    await t.pump(const Duration(seconds: 1));
  }, variant: linux);

  testWidgets('the strip stays where you scrolled it while the codes tick; arrows still bring the selection in',
      (t) async {
    for (var i = 0; i < 20; i++) {
      add('Issuer $i');
    }
    model.setTab(PanelTab.codes);
    await pump(t);
    final list = find.ancestor(of: find.byType(CodeCard).first, matching: find.byType(Scrollable)).first;
    double at() => t.state<ScrollableState>(list).position.pixels;
    // The first code is selected; wheel away from it, then let it tick.
    t.binding.handlePointerEvent(PointerScrollEvent(position: t.getCenter(find.byType(CodeCard).first),
        scrollDelta: const Offset(0, 300)));
    await t.pump();
    expect(at(), 600);
    for (var s = 0; s < 3; s++) {
      await t.pump(const Duration(seconds: 1));
    }
    expect(at(), 600, reason: 'the second tick pulled the strip back to the selected code');
    // Clicking a code (which pastes it) doesn't move the strip either, if it's in view.
    await t.tap(find.widgetWithText(CodeCard, 'Issuer 4'));
    expect(k.selected?.issuer, 'Issuer 4');
    await t.pump(const Duration(seconds: 1));
    expect(at(), 600);
    // Moving the selection off the left edge brings it back into view.
    k.select(k.visible.first.id);
    await t.pump();
    await t.pump();
    expect(at(), 0);
    await t.pump(const Duration(seconds: 31)); // the click's clipboard clear
  }, variant: linux);

  testWidgets('on the Codes tab the search box says it searches codes', (t) async {
    add('Acme');
    model.setTab(PanelTab.codes);
    await pump(t);
    expect(find.text('Search codes…'), findsOneWidget);
    expect(find.textContaining('Search clips'), findsNothing);
    await t.pump(const Duration(seconds: 1));
  }, variant: linux);
}
