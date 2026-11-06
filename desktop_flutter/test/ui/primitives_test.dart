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
}
