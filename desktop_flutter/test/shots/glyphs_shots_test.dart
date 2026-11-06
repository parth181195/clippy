import 'package:clippy_desktop/ui/glyphs.dart';
import 'package:clippy_desktop/ui/primitives.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'shots.dart';

void main() {
  setUpAll(loadSystemFonts);

  testWidgets('glyph sheet and primitives', (t) async {
    final c = ClippyColors.oled();
    await shoot(
      t,
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: clippyTheme(c),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final s in [12.0, 16.0, 28.0])
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Row(children: [
                    for (final g in Glyph.values)
                      Padding(padding: const EdgeInsets.only(right: 14), child: GlyphIcon(g, size: s, color: c.fg, cutout: c.bg)),
                    GlyphIcon(Glyph.star, size: s, color: c.fg, filled: true),
                  ]),
                ),
              Row(children: [
                const KeyHint('Paste', '↵', primary: true),
                const SizedBox(width: 20),
                const KeyHint('Actions', 'Ctrl K'),
                const SizedBox(width: 20),
                TextBtn('Cancel', keys: 'Esc', onPressed: () {}),
                const SizedBox(width: 8),
                PrimaryBtn('Save & paste', keys: 'Ctrl ↵', onPressed: () {}),
                const SizedBox(width: 8),
                IconBtn(Glyph.settings, tooltip: 'Settings', keys: 'Ctrl ,', onPressed: () {}),
                const SizedBox(width: 8),
                const StateDot(DotState.ok),
                const SizedBox(width: 8),
                const StateDot(DotState.warn),
                const SizedBox(width: 8),
                const StateDot(DotState.hollow),
              ]),
              const SizedBox(height: 12),
              Text('Search 214 clips…', style: ClippyText.sans(20, color: c.ink(c.t3))),
              Text('Building an interactive 3D event badge', style: ClippyText.sans(28, height: 33, weight: FontWeight.w600, color: c.fg)),
              Text('vercel.com/blog/building-an-interactive-3d-event-badge', style: ClippyText.mono(12, height: 18, color: c.ink(0.68))),
            ]),
          ),
        ),
      ),
      const Size(900, 330),
      'glyphs',
    );
  }, skip: shotsSkip != null);
}
