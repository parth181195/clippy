import 'dart:math' as math;

import '../../data/clip.dart';
import 'layout.dart';

/// Mosaic's sizes (design extract §3.3): two rows of cards, 131 high, or
/// 272 when a card spans both, with a 40 px band.
const mosaicCardHeight = 131.0;
const mosaicTallHeight = 272.0;
const mosaicBand = 40.0;
const mosaicGap = 10.0;

/// The divider after the pinned clips: 1 px with 6 px margins.
const mosaicDividerWidth = 13.0;

/// The card and tall heights: smaller under the incognito banner, whose
/// body is 248 rather than 288 (X§3.6).
({double card, double tall}) mosaicHeights({bool short = false}) =>
    short ? (card: 111.0, tall: 232.0) : (card: mosaicCardHeight, tall: mosaicTallHeight);

/// Spans both rows: images taller than wide, and text over 120 characters.
bool mosaicTall(ClipSummary c) => switch (c.type) {
      ContentType.image => (c.thumbHeight ?? 0) > (c.thumbWidth ?? 0) && c.thumbWidth != null,
      ContentType.text => c.preview.length > 120,
      _ => false,
    };

/// A card's minimum width in Mosaic (X§3.2.1's Mosaic column).
double mosaicWidth(ClipSummary c, {Density density = Density.comfortable, bool short = false}) {
  final tall = mosaicTall(c);
  final double w = switch (c.type) {
    ContentType.text => tall ? 280 : 300,
    ContentType.code => 300,
    ContentType.link || ContentType.file => 280,
    ContentType.color || ContentType.emoji => 160,
    ContentType.image => () {
        final tw = c.thumbWidth, th = c.thumbHeight;
        if (tw == null || th == null || th == 0) return 280.0;
        final h = mosaicHeights(short: short);
        final body = (tall ? h.tall : h.card) - mosaicBand;
        return (tw / th * body).round().clamp(130, 460).toDouble();
      }(),
  };
  return (w * densityScale(density)).roundToDouble();
}

class MosaicColumn {
  MosaicColumn.divider()
      : divider = true,
        items = const [],
        tall = false;
  MosaicColumn(this.items, {this.tall = false}) : divider = false;

  final bool divider;

  /// Indexes into the clip list: one tall card, or one or two small ones.
  final List<int> items;
  final bool tall;
  double width = 0;
  double left = 0;
}

/// Packs the clips into columns, densely and in list order (plan 2b Call 8):
/// a small card fills the earliest hole above it. Pinned clips pack apart,
/// with the divider column after them.
class MosaicLayout {
  MosaicLayout._(this.columns, this.extent);

  factory MosaicLayout.compute(List<ClipSummary> clips,
      {Density density = Density.comfortable, double pad = 16, bool short = false}) {
    final columns = <MosaicColumn>[];
    void pack(Iterable<int> indexes) {
      final group = <MosaicColumn>[];
      for (final i in indexes) {
        if (mosaicTall(clips[i])) {
          group.add(MosaicColumn([i], tall: true));
          continue;
        }
        final hole = group.where((col) => !col.tall && col.items.length == 1).firstOrNull;
        if (hole != null) {
          hole.items.add(i);
        } else {
          group.add(MosaicColumn([i]));
        }
      }
      columns.addAll(group);
    }

    final pinned = [for (var i = 0; i < clips.length; i++) if (clips[i].isPinned) i];
    final rest = [for (var i = 0; i < clips.length; i++) if (!clips[i].isPinned) i];
    pack(pinned);
    if (pinned.isNotEmpty && rest.isNotEmpty) columns.add(MosaicColumn.divider());
    pack(rest);
    var x = pad;
    for (final col in columns) {
      col.width = col.divider
          ? mosaicDividerWidth
          : col.items.map((i) => mosaicWidth(clips[i], density: density, short: short)).reduce(math.max);
      col.left = x;
      x += col.width + mosaicGap;
    }
    return MosaicLayout._(columns, columns.isEmpty ? 2 * pad : x - mosaicGap + pad);
  }

  final List<MosaicColumn> columns;
  final double extent;

  int? columnOf(int index) {
    for (var c = 0; c < columns.length; c++) {
      if (columns[c].items.contains(index)) return c;
    }
    return null;
  }
}
