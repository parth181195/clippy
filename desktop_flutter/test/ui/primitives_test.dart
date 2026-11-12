import 'package:clippy_desktop/ui/glyphs.dart';
import 'package:clippy_desktop/ui/primitives.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Widget host(Widget child) => MaterialApp(theme: clippyTheme(ClippyColors.oled()), home: Scaffold(body: Center(child: child)));

void main() {
  testWidgets('IconBtn shows its tooltip with the key', (t) async {
    await t.pumpWidget(host(IconBtn(Glyph.star, tooltip: 'Favourite', keys: 'Ctrl S', onPressed: () {})));
    final g = await t.createGesture(kind: PointerDeviceKind.mouse);
    await g.addPointer(location: Offset.zero);
    await g.moveTo(t.getCenter(find.byType(IconBtn)));
    await t.pump(const Duration(seconds: 2));
    expect(find.text('Favourite'), findsOneWidget);
    expect(find.text('Ctrl S'), findsOneWidget);
    await g.removePointer();
  });

  testWidgets('FocusRing draws only on keyboard focus', (t) async {
    await t.pumpWidget(host(Row(mainAxisSize: MainAxisSize.min, children: [
      TextBtn('One', onPressed: () {}),
      TextBtn('Two', onPressed: () {}),
    ])));
    await t.tap(find.text('One'));
    await t.pump();
    expect(find.byKey(focusRingKey), findsNothing); // a pointer press shows no ring
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    expect(find.byKey(focusRingKey), findsOneWidget);
  });

  testWidgets('KeyHint draws the label, then the key', (t) async {
    await t.pumpWidget(host(const KeyHint('Paste', '↵', primary: true)));
    expect(find.text('Paste'), findsOneWidget);
    expect(find.text('↵'), findsOneWidget);
  });

  // Import's Open ran the whole strip's width (the owner, 2026-11-12): a
  // primary button is as wide as its label wherever it may grow, as TextBtn is.
  testWidgets('PrimaryBtn is as wide as its label in a Wrap or a loose Column', (t) async {
    await t.pumpWidget(MaterialApp(
      theme: clippyTheme(ClippyColors.oled()),
      home: Scaffold(
        body: SizedBox(
          width: 1600,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(children: [const SizedBox(width: 420, height: 28), PrimaryBtn('Open', keys: '↵', onPressed: () {})]),
            PrimaryBtn('Open codes', onPressed: () {}),
          ]),
        ),
      ),
    ));
    expect(t.getSize(find.widgetWithText(PrimaryBtn, 'Open')).width, lessThan(200)); // the test font: 1 em a glyph
    expect(t.getTopLeft(find.widgetWithText(PrimaryBtn, 'Open')).dx, 420, reason: 'beside the field, not under it');
    expect(t.getSize(find.widgetWithText(PrimaryBtn, 'Open codes')).width, lessThan(300));
  });
}
