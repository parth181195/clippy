import 'dart:math' as math;
import 'dart:ui';

// A port of v0.4.2 desktop/electron/panel-geometry.ts: where the panel opens.

/// Height of the top/bottom strip and width of the left/right column.
const panelStripHeight = 380.0;
const panelColumnWidth = 420.0;

enum PanelPosition {
  bottom,
  top,
  left,
  right;

  /// Settings `panel_position`; anything unknown is bottom, as in v0.4.2.
  static PanelPosition parse(String value) =>
      PanelPosition.values.firstWhere((p) => p.name == value, orElse: () => PanelPosition.bottom);
}

/// A monitor, in XWayland's global coordinates. (Not `dart:ui`'s `Display`.)
class ScreenDisplay {
  const ScreenDisplay(this.id, this.bounds);
  final String id;
  final Rect bounds;

  @override
  bool operator ==(Object other) => other is ScreenDisplay && other.id == id && other.bounds == bounds;
  @override
  int get hashCode => Object.hash(id, bounds);
  @override
  String toString() => 'ScreenDisplay($id, $bounds)';
}

/// Full-width strips top/bottom, 420 px columns left/right, flush with the edge.
Rect panelBounds(PanelPosition p, Rect b) => switch (p) {
      PanelPosition.top => Rect.fromLTWH(b.left, b.top, b.width, panelStripHeight),
      PanelPosition.left => Rect.fromLTWH(b.left, b.top, panelColumnWidth, b.height),
      PanelPosition.right => Rect.fromLTWH(b.right - panelColumnWidth, b.top, panelColumnWidth, b.height),
      PanelPosition.bottom => Rect.fromLTWH(b.left, b.bottom - panelStripHeight, b.width, panelStripHeight),
    };

double _sq(double n) => n * n;

/// Squared distance from [p] to the nearest point of [r] (0 inside it).
double _distanceToRect(Offset p, Rect r) {
  final dx = math.max(math.max(r.left - p.dx, 0.0), p.dx - r.right);
  final dy = math.max(math.max(r.top - p.dy, 0.0), p.dy - r.bottom);
  return _sq(dx) + _sq(dy);
}

ScreenDisplay _nearest(List<ScreenDisplay> items, double Function(ScreenDisplay) score) =>
    items.reduce((best, d) => score(d) < score(best) ? d : best);

/// The display the panel opens on:
///  1. the shell's monitor: the display whose centre is nearest its centre;
///  2. the cursor: the display containing it, else the nearest one;
///  3. the primary display.
({ScreenDisplay display, String source}) pickDisplay(
  List<ScreenDisplay> all,
  ScreenDisplay primary, {
  Rect? shellMonitor,
  Offset? cursor,
}) {
  if (all.isEmpty) return (display: primary, source: 'primary');
  if (shellMonitor != null) {
    final c = shellMonitor.center;
    return (display: _nearest(all, (d) => _sq(d.bounds.center.dx - c.dx) + _sq(d.bounds.center.dy - c.dy)), source: 'shell');
  }
  if (cursor != null && cursor.dx.isFinite && cursor.dy.isFinite) {
    return (display: _nearest(all, (d) => _distanceToRect(cursor, d.bounds)), source: 'cursor');
  }
  return (display: primary, source: 'primary');
}

/// The extension's `PointerMonitor() → (iiii)` reply as a Rect, or null.
Rect? monitorRectFromReply(List<int> v) {
  if (v.length != 4 || v[2] <= 0 || v[3] <= 0) return null;
  return Rect.fromLTWH(v[0].toDouble(), v[1].toDouble(), v[2].toDouble(), v[3].toDouble());
}
