import 'package:flutter/material.dart';

import '../../data/clip.dart';
import '../../data/clippy_db.dart';
import '../../ui/glyphs.dart';
import '../../ui/oklch.dart';
import '../../ui/tokens.dart';
import '../clip_meta.dart';
import '../layouts/layout.dart';
import '../strip_layout.dart';
import 'card_body.dart';
import 'hover_bar.dart';

export 'hover_bar.dart' show ClipCardActions;

/// Card height in Cards (X§2.3); 232 under the incognito banner (M3).
const cardHeight = 272.0;
const bandHeight = 48.0;

/// A clip as a v2 card (design extract §3.2.1): an app-tinted band over a
/// per-type body, the hover bar, and the multi-select order badge.
class ClipCard extends StatefulWidget {
  const ClipCard({
    super.key,
    required this.db,
    required this.clip,
    required this.query,
    this.hint,
    this.hovered = false,
    this.chosen = false,
    this.order,
    this.multi = false,
    required this.actions,
    this.now,
    this.height = cardHeight,
    this.density = Density.comfortable,
    this.bandHeight = 48,
    this.width,
    this.selected = false,
    this.masked = false,
  });

  /// A secret not revealed: the body shows dots (plan 3 Call 4).
  final bool masked;

  final Density density;

  /// Mosaic: a 40 px band with a 20 px tile and 44 px emoji (X§3.3).
  final double bandHeight;

  /// Mosaic: the column's width rather than the card's own.
  final double? width;

  /// Mosaic has no stage: the selected card gets the ring, and an image's
  /// band adds its size.
  final bool selected;

  final ClippyDb db;
  final ClipSummary clip;
  final String query;

  /// The Ctrl+1–9 digit for this position, if it has one (Call 7).
  final int? hint;

  /// Forced hover (shots); the card also tracks the pointer itself.
  final bool hovered;

  /// In the multi-selection: the ring, and [order] as the badge.
  final bool chosen;
  final int? order;

  /// A multi-selection is open: no hover bar on any card.
  final bool multi;
  final ClipCardActions actions;
  final DateTime? now;
  final double height;

  @override
  State<ClipCard> createState() => _ClipCardState();
}

class _ClipCardState extends State<ClipCard> {
  bool _pointer = false;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    final clip = widget.clip;
    final hovered = widget.hovered || _pointer;
    final width = widget.width ?? cardWidth(clip, density: widget.density);
    final bar = (hovered || widget.selected) && !widget.multi && !widget.chosen && widget.order == null;
    return MouseRegion(
      onEnter: (_) => setState(() => _pointer = true),
      onExit: (_) => setState(() => _pointer = false),
      child: SizedBox(
        width: width,
        height: widget.height,
        child: Stack(clipBehavior: Clip.none, children: [
          Positioned.fill(
            child: Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(8)),
              foregroundDecoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: c.ink(hovered ? 0.32 : 0.06)),
              ),
              child: Column(children: [
                Band(
                  clip: clip,
                  hint: hovered || widget.selected ? null : widget.hint,
                  now: widget.now ?? DateTime.now(),
                  height: widget.bandHeight,
                  size: widget.selected && clip.type == ContentType.image ? widget.db.imageSize(clip.id) : null,
                ),
                Expanded(
                  child: CardBody(db: widget.db, clip: clip, query: widget.query, width: width,
                      height: widget.height - widget.bandHeight,
                      emojiSize: widget.bandHeight < 48 ? 44 : 72,
                      masked: widget.masked),
                ),
              ]),
            ),
          ),
          if (widget.chosen || widget.selected) const ChosenRing(),
          if (bar) Positioned(right: 8, bottom: 8, child: HoverBar(clip: clip, actions: widget.actions)),
          if (widget.order != null)
            Positioned(
              right: 10,
              bottom: 10,
              child: Container(
                width: 24,
                height: 24,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: c.ring, borderRadius: BorderRadius.circular(4)),
                child: Text('${widget.order}',
                    style: ClippyText.sans(13, weight: FontWeight.w600, tabular: true, color: c.bg)),
              ),
            ),
        ]),
      ),
    );
  }
}

/// The 2 px ring at offset 2 around a chosen (or, in Mosaic, selected) card.
class ChosenRing extends StatelessWidget {
  const ChosenRing({super.key, this.radius = 8});
  final double radius;

  @override
  Widget build(BuildContext context) => Positioned(
        left: -4,
        top: -4,
        right: -4,
        bottom: -4,
        child: IgnorePointer(
          child: DecoratedBox(
            key: const ValueKey('chosen-ring'),
            decoration: BoxDecoration(
              border: Border.all(color: ClippyColors.of(context).ring, width: 2),
              borderRadius: BorderRadius.circular(radius + 4),
            ),
          ),
        ),
      );
}

/// The band (X§3.2.1): the source in the app's colour, the time and the
/// code language, the favourite star, the Ctrl hint and the app tile.
class Band extends StatelessWidget {
  const Band({super.key, required this.clip, required this.hint, required this.now, this.height = bandHeight, this.size});
  final ClipSummary clip;
  final int? hint;
  final DateTime now;
  final double height;

  /// An image's size, shown when it's selected in Mosaic (X§3.3).
  final ({int width, int height})? size;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    final phone = clip.sourceDeviceName;
    final mark = phone == null ? appMark(clip.sourceApp) : null;
    final time = relativeTime(clip.createdAt, now);
    final name = phone ?? mark?.name ?? time;
    final sub = [
      if (phone != null || mark != null) time,
      if (clip.type == ContentType.code) ?codeLanguage(clip.preview),
      if (size case final s?) '${s.width} × ${s.height}',
    ].join(' · ');
    final tint = mark == null ? Color.alphaBlend(c.ink(0.07), c.card) : mixOklch(mark.color, c.card, c.bm);
    return Container(
      height: height,
      color: tint,
      padding: const EdgeInsets.only(left: 12, right: 10),
      child: Row(children: [
        Expanded(
          child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start,
              children: [
            Text(name, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: ClippyText.sans(14, weight: FontWeight.w600, color: c.fg)),
            if (sub.isNotEmpty) ...[
              const SizedBox(height: 1),
              Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: ClippyText.sans(12, tabular: true, color: c.fg.withValues(alpha: 0.8))),
            ],
          ]),
        ),
        if (clip.isFavorite) ...[
          const SizedBox(width: 8),
          GlyphIcon(Glyph.star, size: 12, color: c.fg, filled: true),
        ],
        if (hint != null) ...[
          const SizedBox(width: 8),
          Text('$hint', style: ClippyText.sans(12, tabular: true, color: c.fg.withValues(alpha: 0.7))),
        ],
        if (mark != null) ...[
          const SizedBox(width: 8),
          AppTile(mark: mark, size: height < 48 ? 20 : 24),
        ],
        if (phone != null) ...[
          const SizedBox(width: 8),
          GlyphIcon(Glyph.phone, size: 14, color: c.fg.withValues(alpha: 0.8)),
        ],
      ]),
    );
  }
}

/// An app's letter tile in its colour (P03-30 changed on purpose).
class AppTile extends StatelessWidget {
  const AppTile({super.key, required this.mark, required this.size});
  final AppMark mark;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        key: const ValueKey('app-tile'),
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: mark.color, borderRadius: BorderRadius.circular(size >= 21 ? 6 : 3)),
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(size >= 21 ? 6 : 3),
          border: Border.all(color: const Color(0x2EFFFFFF)),
        ),
        child: Text(mark.initial,
            style: ClippyText.sans((size * 0.6).roundToDouble(), weight: FontWeight.w600, color: const Color(0xFFFFFFFF))),
      );
}
