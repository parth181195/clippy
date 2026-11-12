import 'package:clippy_desktop/ui/sideways.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The vertical wheel moves a horizontal view sideways at 2× (P03-31), as the
/// clips strip does: the codes strip, pairing, adding a code and colour detail
/// had no way to scroll with a wheel (the owner, 2026-11-12).
void main() {
  testWidgets('the vertical wheel scrolls a sideways view at 2× the delta', (t) async {
    t.view.physicalSize = const Size(800, 200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const MaterialApp(
      home: Scaffold(body: SidewaysScrollView(child: SizedBox(width: 3000, height: 100, child: Placeholder()))),
    ));
    const center = Offset(400, 50); // inside the 800-wide view (the child's own centre is off-screen)
    t.binding.handlePointerEvent(PointerScrollEvent(position: center, scrollDelta: const Offset(0, 100)));
    await t.pump();
    expect(t.state<ScrollableState>(find.byType(Scrollable)).position.pixels, 200);
    t.binding.handlePointerEvent(PointerScrollEvent(position: center, scrollDelta: const Offset(0, -500)));
    await t.pump();
    expect(t.state<ScrollableState>(find.byType(Scrollable)).position.pixels, 0, reason: 'clamped at the start');
  });
}
