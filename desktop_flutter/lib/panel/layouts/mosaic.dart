import 'package:flutter/material.dart';

import '../../data/clippy_db.dart';
import '../../ui/sideways.dart';
import '../../ui/tokens.dart';
import '../cards/clip_card.dart';
import '../panel_callbacks.dart';
import '../panel_model.dart';
import '../strip.dart' show StripScrollThumb;
import 'interactions.dart';
import 'layout.dart';
import 'mosaic_layout.dart';

/// Mosaic (design extract §3.3, P03-13 changed on purpose): two rows of
/// cards packed densely, scrolled sideways. No stage: the selected card gets
/// the ring.
class Mosaic extends StatefulWidget {
  const Mosaic({
    super.key,
    required this.model,
    required this.db,
    required this.controller,
    required this.on,
    this.density = Density.comfortable,
    this.short = false,
  });

  /// Under the incognito banner.
  final bool short;

  final PanelModel model;
  final ClippyDb db;
  final ScrollController controller;
  final PanelCallbacks on;
  final Density density;

  @override
  State<Mosaic> createState() => _MosaicState();
}

class _MosaicState extends State<Mosaic> {
  final _metrics = ValueNotifier<ScrollMetrics?>(null);
  int? _revealed;

  PanelModel get m => widget.model;

  @override
  void initState() {
    super.initState();
    m.addListener(_onModel);
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());
  }

  @override
  void dispose() {
    m.removeListener(_onModel);
    _metrics.dispose();
    super.dispose();
  }

  void _onModel() {
    if (m.selectedId != _revealed) WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());
  }

  void _reveal() {
    if (!mounted || !widget.controller.hasClients) return;
    _revealed = m.selectedId;
    final layout = MosaicLayout.compute(m.clips, density: widget.density, short: widget.short);
    final c = layout.columnOf(m.selectedIndex);
    if (c == null) return;
    final col = layout.columns[c];
    final p = widget.controller.position;
    final left = col.left - 16, right = col.left + col.width + 16;
    var to = p.pixels;
    if (left < to) {
      to = left;
    } else if (right > to + p.viewportDimension) {
      to = right - p.viewportDimension;
    }
    if (to != p.pixels) widget.controller.jumpTo(to.clamp(0, p.maxScrollExtent));
  }

  bool _onScroll(Notification n) {
    if (n is ScrollMetricsNotification) _metrics.value = n.metrics;
    if (n is ScrollUpdateNotification) _metrics.value = n.metrics;
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    final clips = m.clips;
    final layout = MosaicLayout.compute(clips, density: widget.density, short: widget.short);
    final chosen = m.chosen;
    final selected = m.multi ? -1 : m.selectedIndex;
    final now = m.now();
    final heights = mosaicHeights(short: widget.short);
    Widget card(int i, double width) {
      final clip = clips[i];
      final order = chosen.indexOf(clip.id);
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => clickClip(m, clip.id),
        onSecondaryTapUp: (d) => openClipMenu(m, clip.id, d.globalPosition),
        child: ClipCard(
          db: widget.db,
          clip: clip,
          query: m.query,
          hint: i < 9 ? i + 1 : null,
          width: width,
          height: mosaicTall(clip) ? heights.tall : heights.card,
          bandHeight: mosaicBand,
          selected: i == selected,
          chosen: order >= 0,
          order: order >= 0 ? order + 1 : null,
          multi: m.multi,
          density: widget.density,
          actions: cardActions(m, widget.on, clip),
          masked: m.isMasked(clip),
          now: now,
        ),
      );
    }

    return Listener(
      onPointerSignal: (e) => scrollSideways(widget.controller, e),
      child: Stack(children: [
        NotificationListener<Notification>(
          onNotification: _onScroll,
          child: ListView.builder(
            controller: widget.controller,
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            itemCount: layout.columns.length,
            itemBuilder: (context, k) {
              final col = layout.columns[k];
              final last = k == layout.columns.length - 1;
              final Widget body = col.divider
                  ? Container(
                      key: const ValueKey('pinned-hairline'),
                      width: 1,
                      margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 24),
                      color: c.ink(c.hl),
                    )
                  : SizedBox(
                      width: col.width,
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        card(col.items.first, col.width),
                        if (col.items.length > 1) ...[const SizedBox(height: mosaicGap), card(col.items[1], col.width)],
                      ]),
                    );
              return Padding(padding: EdgeInsets.only(right: last ? 0 : mosaicGap), child: body);
            },
          ),
        ),
        StripScrollThumb(metrics: _metrics, panelWidth: MediaQuery.sizeOf(context).width),
      ]),
    );
  }
}
