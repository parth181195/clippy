import 'dart:ui';

import 'package:clippy_desktop/panel/geometry.dart';
import 'package:flutter_test/flutter_test.dart';

// Ported from v0.4.2 desktop/electron/panel-geometry.test.ts.
// The loop's layout: a 2560x1440 primary with a 1920x1080 to its right.
const big = ScreenDisplay('1', Rect.fromLTWH(0, 0, 2560, 1440));
const side = ScreenDisplay('2', Rect.fromLTWH(2560, 0, 1920, 1080));
const displays = [big, side];

void main() {
  group('panelBounds', () {
    test('docks to each edge of a display at the origin', () {
      final b = big.bounds;
      expect(panelBounds(PanelPosition.bottom, b), const Rect.fromLTWH(0, 1060, 2560, 380));
      expect(panelBounds(PanelPosition.top, b), const Rect.fromLTWH(0, 0, 2560, 380));
      expect(panelBounds(PanelPosition.left, b), const Rect.fromLTWH(0, 0, 420, 1440));
      expect(panelBounds(PanelPosition.right, b), const Rect.fromLTWH(2140, 0, 420, 1440));
    });

    test('docks to each edge of an offset display, sized to it', () {
      final b = side.bounds;
      expect(panelBounds(PanelPosition.bottom, b), const Rect.fromLTWH(2560, 700, 1920, 380));
      expect(panelBounds(PanelPosition.top, b), const Rect.fromLTWH(2560, 0, 1920, 380));
      expect(panelBounds(PanelPosition.left, b), const Rect.fromLTWH(2560, 0, 420, 1080));
      expect(panelBounds(PanelPosition.right, b), const Rect.fromLTWH(4060, 0, 420, 1080));
    });

    test('handles a display above-left of the primary (negative origin)', () {
      expect(panelBounds(PanelPosition.bottom, const Rect.fromLTWH(-1920, -1080, 1920, 1080)),
          const Rect.fromLTWH(-1920, -380, 1920, 380));
    });

    test('treats an unknown position as bottom', () {
      expect(PanelPosition.parse('sideways'), PanelPosition.bottom);
      expect(PanelPosition.parse('left'), PanelPosition.left);
    });
  });

  group('pickDisplay', () {
    test("uses the shell's monitor when it has one", () {
      expect(pickDisplay(displays, big, shellMonitor: side.bounds), (display: side, source: 'shell'));
      expect(pickDisplay(displays, big, shellMonitor: big.bounds), (display: big, source: 'shell'));
    });

    // XWayland's cursor point is stale while the pointer is over Wayland windows.
    test('prefers the shell over a stale cursor point', () {
      expect(pickDisplay(displays, big, shellMonitor: side.bounds, cursor: const Offset(100, 100)),
          (display: side, source: 'shell'));
    });

    test('matches the nearest centre when the rectangles differ slightly', () {
      expect(pickDisplay(displays, big, shellMonitor: const Rect.fromLTWH(2550, 4, 1930, 1070)).display, side);
    });

    test('falls back to the display containing the cursor', () {
      expect(pickDisplay(displays, big, cursor: const Offset(3000, 500)), (display: side, source: 'cursor'));
      expect(pickDisplay(displays, side, cursor: const Offset(10, 1400)), (display: big, source: 'cursor'));
    });

    test('takes the nearest display when the cursor is in no display', () {
      expect(pickDisplay(displays, big, cursor: const Offset(4000, 1300)).display, side);
      expect(pickDisplay(displays, side, cursor: const Offset(-50, 20)).display, big);
    });

    test('falls back to the primary with no hints', () {
      expect(pickDisplay(displays, side), (display: side, source: 'primary'));
      expect(pickDisplay(displays, big, cursor: const Offset(double.nan, 0)), (display: big, source: 'primary'));
    });

    test('returns the primary when there are no displays', () {
      expect(pickDisplay(const [], big, shellMonitor: side.bounds), (display: big, source: 'primary'));
    });
  });

  group('monitorRectFromReply', () {
    test('reads an (iiii) reply', () {
      expect(monitorRectFromReply([2560, 0, 1920, 1080]), const Rect.fromLTWH(2560, 0, 1920, 1080));
      expect(monitorRectFromReply([-1920, -1080, 1920, 1080]), const Rect.fromLTWH(-1920, -1080, 1920, 1080));
    });

    test('rejects anything else', () {
      expect(monitorRectFromReply([]), isNull);
      expect(monitorRectFromReply([0, 0, 1920]), isNull);
      expect(monitorRectFromReply([0, 0, 0, 1080]), isNull);
      expect(monitorRectFromReply([0, 0, 1920, -1]), isNull);
    });
  });
}
