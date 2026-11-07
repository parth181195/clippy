import 'dart:math';
import 'dart:ui';

const editorToolbar = 52.0, editorPadding = 12.0;

/// The editor's window and canvas for a [shot] on a [monitor] (plan 6 Call 8):
/// at most 1200 × 800 logical, or 90% of the monitor; at least 640 × 240; the
/// shot fits inside (never enlarged); centred on the monitor.
({Rect window, Size canvas, double scale}) editorLayout(Size shot, Rect monitor) {
  final maxW = min(1200.0, (monitor.width * 0.9).floorToDouble());
  final maxH = min(800.0, (monitor.height * 0.9).floorToDouble());
  final availW = maxW - 2 * editorPadding, availH = maxH - editorToolbar - 2 * editorPadding;
  final scale = [1.0, availW / shot.width, availH / shot.height].reduce(min);
  final canvas = Size(shot.width * scale, shot.height * scale);
  final w = max(640.0, (canvas.width + 2 * editorPadding).ceilToDouble());
  final h = max(240.0, (canvas.height + editorToolbar + 2 * editorPadding).ceilToDouble());
  final left = monitor.left + ((monitor.width - w) / 2).floorToDouble();
  final top = monitor.top + ((monitor.height - h) / 2).floorToDouble();
  return (window: Rect.fromLTWH(left, top, w, h), canvas: canvas, scale: scale);
}
