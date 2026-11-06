import 'dart:math' as math;

import '../data/clip.dart';
import 'layouts/layout.dart';

/// Where each card sits in the Cards strip (design extract §2.3, §3.2.1),
/// computed from the summaries alone: scrolling the selection into view never
/// waits for a layout pass, and the list stays lazy.

/// The strip's side padding and the gap between cards.
const stripPad = 16.0;
const cardGap = 12.0;

/// The pinned group's closing hairline: 1 px with 4 px margins, then a gap.
const hairlineSlot = 4.0 + 1 + 4 + cardGap;

/// A card body's height in Cards (272 − the 48 px band).
const cardBodyHeight = 224.0;

double cardWidth(ClipSummary c, {Density density = Density.comfortable}) =>
    (_baseWidth(c) * densityScale(density)).roundToDouble();

double _baseWidth(ClipSummary c) => switch (c.type) {
      ContentType.text => 248,
      ContentType.link => 248,
      ContentType.code => 280,
      ContentType.color => 180,
      ContentType.emoji => 180,
      ContentType.file => 220,
      ContentType.image => _imageWidth(c),
    };

double _imageWidth(ClipSummary c) {
  final w = c.thumbWidth, h = c.thumbHeight;
  if (w == null || h == null || w <= 0 || h <= 0) return 248;
  return (w / h * cardBodyHeight).round().clamp(150, 460).toDouble();
}

/// The stage: 620 wide on a panel 1920 or wider, else 520 (§3.2.2).
double stageWidth(double panelWidth) => panelWidth >= 1920 ? 620 : 520;

class StripLayout {
  StripLayout._(this.lefts, this.widths, this.hairlineAfter, this.extent);

  /// [stageIndex] is the clip drawn as the stage, at the stage's width.
  factory StripLayout.compute(List<ClipSummary> clips,
      {int? stageIndex, required double panelWidth, Density density = Density.comfortable}) {
    final lefts = <double>[], widths = <double>[];
    var lastPinned = -1;
    for (var i = 0; i < clips.length && clips[i].isPinned; i++) {
      lastPinned = i;
    }
    final hairline = lastPinned >= 0 && lastPinned < clips.length - 1 ? lastPinned : null;
    var x = stripPad;
    for (var i = 0; i < clips.length; i++) {
      final w = i == stageIndex ? stageWidth(panelWidth) : cardWidth(clips[i], density: density);
      lefts.add(x);
      widths.add(w);
      x += w + cardGap;
      if (i == hairline) x += hairlineSlot;
    }
    final extent = clips.isEmpty ? 2 * stripPad : x - cardGap + stripPad;
    return StripLayout._(lefts, widths, hairline, extent);
  }

  final List<double> lefts;
  final List<double> widths;

  /// The index of the last pinned clip when a hairline follows it.
  final int? hairlineAfter;

  /// The strip's whole scrollable width.
  final double extent;

  /// The smallest scroll offset change that shows item [index] with the
  /// strip's padding around it.
  double reveal(int index, {required double viewport, required double offset}) {
    final left = lefts[index] - stripPad, right = lefts[index] + widths[index] + stripPad;
    var next = offset;
    if (left < offset) {
      next = left;
    } else if (right > offset + viewport) {
      next = right - viewport;
    }
    return next.clamp(0, math.max(0, extent - viewport)).toDouble();
  }
}
