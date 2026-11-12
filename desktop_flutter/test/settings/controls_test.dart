import 'package:clippy_desktop/settings/controls.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final linux = TargetPlatformVariant.only(TargetPlatform.linux);

  Future<void> pump(WidgetTester t, Widget w) async {
    await t.pumpWidget(MaterialApp(
      theme: clippyTheme(ClippyColors.oled()),
      home: Scaffold(body: Center(child: w)),
    ));
    await t.pump();
  }

  testWidgets('toggle: a click and Space flip it', (t) async {
    var v = false;
    await pump(t, StatefulBuilder(builder: (context, set) => SettingsToggle(value: v, onChanged: (n) => set(() => v = n))));
    await t.tap(find.byType(SettingsToggle), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(v, true);
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.pump();
    expect(v, false);
  }, variant: linux);

  testWidgets('segmented: a click picks, ← → move', (t) async {
    var v = 'b';
    await pump(t, StatefulBuilder(
        builder: (context, set) => SettingsSegmented<String>(
            options: const [('a', 'Auto'), ('b', 'Dark'), ('c', 'Light')], value: v, onChanged: (n) => set(() => v = n))));
    await t.tap(find.text('Light'), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(v, 'c');
    await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await t.pump();
    expect(v, 'a');
    await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft); // stays at the end
    await t.pump();
    expect(v, 'a');
  }, variant: linux);

  testWidgets('stepper: − and + walk the steps and stop at the ends; ← → too', (t) async {
    var v = 500;
    await pump(t, StatefulBuilder(
        builder: (context, set) => SettingsStepper(value: v, steps: historySteps, onChanged: (n) => set(() => v = n))));
    expect(find.text('500'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('step-up')), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(v, 1000);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await t.pump();
    expect(v, 250); // v0.4.2's steps
    v = 10000;
    await pump(t, StatefulBuilder(
        builder: (context, set) => SettingsStepper(value: v, steps: historySteps, onChanged: (n) => set(() => v = n))));
    expect(find.text('10 000'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('step-up')), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(v, 10000);
    // A value between steps (saved by v0.4.2's slider) steps to its neighbours.
    v = 750;
    await pump(t, StatefulBuilder(
        builder: (context, set) => SettingsStepper(value: v, steps: historySteps, onChanged: (n) => set(() => v = n))));
    await t.tap(find.byKey(const ValueKey('step-down')), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(v, 500);
  }, variant: linux);

  testWidgets('text input: Enter submits, and it shows its error', (t) async {
    final got = <String>[];
    await pump(t, SettingsTextInput(value: '#fff', onSubmitted: got.add, error: 'Not a colour'));
    expect(find.text('Not a colour'), findsOneWidget);
    await t.enterText(find.byType(EditableText), '#123456');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump();
    expect(got, ['#123456']);
  }, variant: linux);

  testWidgets('shortcut field: keycaps, Change captures a chord, Esc cancels, Clear unsets', (t) async {
    final got = <String>[];
    await pump(t, ShortcutField(chord: 'Ctrl+Alt+V', onChanged: got.add, optional: true));
    expect([for (final k in t.widgetList<Keycap>(find.byType(Keycap))) k.label], ['Ctrl', 'Alt', 'V']);
    await t.tap(find.text('Change'), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(find.text('Press keys…'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.keyK); // no modifier: not taken
    await t.pump();
    expect(got, isEmpty);
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.pump();
    expect(find.text('Ctrl Shift …'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.keyK);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
    expect(got, ['Ctrl+Shift+K']);
    await t.tap(find.text('Change'), kind: PointerDeviceKind.mouse);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.f9); // an F-key needs no modifier
    await t.pump();
    expect(got.last, 'F9');
    await t.tap(find.text('Change'), kind: PointerDeviceKind.mouse);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    expect(find.text('Press keys…'), findsNothing);
    expect(got.length, 2);
    await t.tap(find.text('Clear'), kind: PointerDeviceKind.mouse);
    expect(got.last, '');
  }, variant: linux);

  testWidgets('shortcut field: a required chord has no Clear; an empty one says Not set', (t) async {
    await pump(t, ShortcutField(chord: '', onChanged: (_) {}));
    expect(find.text('Not set'), findsOneWidget);
    expect(find.text('Clear'), findsNothing);
    expect(find.text('Set'), findsOneWidget);
  }, variant: linux);

  test('chords keep the order Ctrl, Alt, Shift, Super', () {
    expect(chordOf(ctrl: true, alt: false, shift: true, meta: true, key: 'K'), 'Ctrl+Shift+Super+K');
    expect(chordOf(ctrl: false, alt: false, shift: false, meta: false, key: 'K'), isNull);
    expect(chordOf(ctrl: false, alt: false, shift: false, meta: false, key: 'F12'), 'F12');
    // Shift alone isn't a modifier (plan 7 Call 10); with an F-key or another modifier it's fine.
    expect(chordOf(ctrl: false, alt: false, shift: true, meta: false, key: 'A'), isNull);
    expect(chordOf(ctrl: false, alt: false, shift: true, meta: false, key: 'F5'), 'Shift+F5');
    expect(chordOf(ctrl: true, alt: false, shift: true, meta: false, key: 'A'), 'Ctrl+Shift+A');
  });

  // Final review: Enter on a Tab-focused Clear bubbled up and started a capture.
  testWidgets('Enter on the focused Clear clears, not captures', (t) async {
    final got = <String>[];
    await pump(t, ShortcutField(chord: 'Ctrl+Alt+V', onChanged: got.add, optional: true));
    Focus.of(t.element(find.text('Clear'))).requestFocus();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pump();
    expect(find.text('Press keys…'), findsNothing);
    expect(got, ['']);
  }, variant: linux);

  // A real click has frames between press and release; t.tap has none. A
  // control that isn't focused yet takes focus on the press and draws its
  // ring: that frame must not rebuild what the release lands on (the owner,
  // 2026-11-12: "click twice to select layout").
  Future<void> click(WidgetTester t, Finder f) async {
    final g = await t.startGesture(t.getCenter(f), kind: PointerDeviceKind.mouse);
    await t.pump(const Duration(milliseconds: 16));
    await t.pump(const Duration(milliseconds: 16));
    await g.up();
    await t.pump();
  }

  group('one click, not yet focused', () {
    testWidgets('the layout picker picks', (t) async {
      var v = 'cards';
      await pump(t, StatefulBuilder(builder: (context, set) => LayoutPicker(value: v, onChanged: (n) => set(() => v = n))));
      await click(t, find.byKey(const ValueKey('layout-thumb-mosaic')));
      expect(v, 'mosaic');
    }, variant: linux);

    testWidgets('a segmented choice picks', (t) async {
      var v = 'b';
      await pump(t, StatefulBuilder(
          builder: (context, set) => SettingsSegmented<String>(
              options: const [('a', 'Auto'), ('b', 'Dark'), ('c', 'Light')], value: v, onChanged: (n) => set(() => v = n))));
      await click(t, find.text('Light'));
      expect(v, 'c');
    }, variant: linux);

    testWidgets('an accent swatch picks', (t) async {
      var v = '#111111';
      await pump(t, StatefulBuilder(
          builder: (context, set) => AccentSwatches(
              presets: const [(name: 'One', hex: '#111111'), (name: 'Two', hex: '#222222')],
              value: v,
              onChanged: (n) => set(() => v = n))));
      await click(t, find.byKey(const ValueKey('accent-Two')));
      expect(v, '#222222');
    }, variant: linux);

    testWidgets('the stepper steps', (t) async {
      var v = 500;
      await pump(t, StatefulBuilder(
          builder: (context, set) =>
              SettingsStepper(value: v, steps: historySteps, onChanged: (n) => set(() => v = n))));
      await click(t, find.byKey(const ValueKey('step-up')));
      expect(v, 1000);
    }, variant: linux);

    testWidgets("a shortcut field's Clear clears and Change captures", (t) async {
      final got = <String>[];
      await pump(t, ShortcutField(chord: 'Ctrl+Alt+V', onChanged: got.add, optional: true));
      await click(t, find.text('Clear'));
      expect(got, ['']);
    }, variant: linux);

    testWidgets("a shortcut field's Change captures on the first click", (t) async {
      await pump(t, ShortcutField(chord: 'Ctrl+Alt+V', onChanged: (_) {}, optional: true));
      await click(t, find.text('Change'));
      expect(find.text('Press keys…'), findsOneWidget);
    }, variant: linux);
  });
}
