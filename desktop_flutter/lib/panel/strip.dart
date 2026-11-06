import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/clip.dart';
import '../data/clippy_db.dart';
import '../paste/paste_service.dart';
import '../ui/tokens.dart';
import 'cards/clip_card.dart';
import 'cards/stage.dart';
import 'panel_callbacks.dart';
import 'panel_model.dart';
import 'layouts/layout.dart';
import 'strip_layout.dart';

/// The Cards strip (design extract §3.2): a lazy horizontal list, the
/// selected clip as the stage, pinned clips closed by a hairline, the
/// vertical wheel scrolling sideways at 2× (P03-31), and the selection kept
/// in view (P02-21, P03-10). Widths come from [StripLayout], never from a
/// layout pass.
class Strip extends StatefulWidget {
  const Strip({
    super.key,
    required this.model,
    required this.db,
    required this.controller,
    required this.on,
    required this.panelWidth,
    this.density = Density.comfortable,
  });

  final Density density;

  final PanelModel model;
  final ClippyDb db;
  final ScrollController controller;
  final PanelCallbacks on;
  final double panelWidth;

  @override
  State<Strip> createState() => _StripState();
}

class _StripState extends State<Strip> {
  int? _revealed;

  /// The list's scroll metrics, for the thumb: known only after layout.
  final _metrics = ValueNotifier<ScrollMetrics?>(null);

  PanelModel get m => widget.model;

  int? get _stageIndex => m.multi || m.selectedIndex < 0 ? null : m.selectedIndex;

  StripLayout get _layout =>
      StripLayout.compute(m.clips, stageIndex: _stageIndex, panelWidth: widget.panelWidth, density: widget.density);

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

  bool _onScroll(Notification n) {
    if (n is ScrollMetricsNotification) _metrics.value = n.metrics;
    if (n is ScrollUpdateNotification) _metrics.value = n.metrics;
    return false;
  }

  void _onModel() {
    if (m.selectedId != _revealed) WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());
  }

  /// Keeps the selected clip in view, scrolling as little as possible.
  void _reveal() {
    if (!mounted || !widget.controller.hasClients) return;
    final i = m.selectedIndex;
    _revealed = m.selectedId;
    if (i < 0) return;
    final p = widget.controller.position;
    final to = _layout.reveal(i, viewport: p.viewportDimension, offset: p.pixels);
    if (to != p.pixels) widget.controller.jumpTo(to.clamp(0, p.maxScrollExtent));
  }

  void _wheel(PointerSignalEvent e) {
    if (e is! PointerScrollEvent || e.scrollDelta.dy == 0 || e.scrollDelta.dx != 0) return;
    GestureBinding.instance.pointerSignalResolver.register(e, (event) {
      final p = widget.controller.position;
      final dy = (event as PointerScrollEvent).scrollDelta.dy;
      widget.controller.jumpTo((p.pixels + dy * 2).clamp(0, p.maxScrollExtent));
    });
  }

  void _click(int id) {
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed) {
      m.toggleChosen(id);
    } else if (keys.isShiftPressed) {
      m.chooseRangeTo(id);
    } else {
      if (m.multi) m.clearChosen();
      m.select(id);
    }
  }

  ClipCardActions _actions(ClipSummary c) {
    final send = widget.on.send;
    return ClipCardActions(
      onSend: send == null ? null : () => send(c.id),
      onFavourite: () => m.toggleFavourite(c.id),
      onPin: () => m.togglePin(c.id),
      onEdit: () => m.startEdit(c.id),
      onDelete: () => m.delete(c.id),
    );
  }

  StageActions _stageActions(ClipSummary c) {
    final s = stageSecondaryFor(c.type);
    final on = widget.on;
    final VoidCallback? run = switch (s?.kind) {
      StageSecondaryKind.edit => () => m.startEdit(c.id),
      StageSecondaryKind.open when on.open != null => () => on.open!(c.id),
      StageSecondaryKind.copyOnly when on.copyOnly != null => () => on.copyOnly!(c.id),
      _ => null,
    };
    return StageActions(
      onPaste: () => on.paste(c.id, PasteMode.normal),
      secondary: s == null || run == null ? null : (label: s.label, keys: s.keys, run: run),
      send: on.send == null ? null : (label: on.sendLabel ?? 'Send to phone', run: () => on.send!(c.id)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    final layout = _layout;
    final clips = m.clips;
    final stage = _stageIndex;
    final chosen = m.chosen;
    final now = m.now();
    return Listener(
      onPointerSignal: _wheel,
      child: Stack(children: [
        NotificationListener<Notification>(
          onNotification: _onScroll,
          child: ListView.builder(
          controller: widget.controller,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(stripPad, 4, stripPad, 12),
          itemCount: clips.length,
          itemBuilder: (context, i) {
            final clip = clips[i];
            final order = chosen.indexOf(clip.id);
            final Widget item = i == stage
                ? Stage(
                    db: widget.db,
                    clip: clip,
                    query: m.query,
                    width: layout.widths[i],
                    now: now,
                    actions: _stageActions(clip),
                    bar: _actions(clip),
                  )
                : ClipCard(
                    db: widget.db,
                    clip: clip,
                    query: m.query,
                    hint: i < 9 ? i + 1 : null,
                    chosen: order >= 0,
                    order: order >= 0 ? order + 1 : null,
                    multi: m.multi,
                    density: widget.density,
                    actions: _actions(clip),
                    now: now,
                  );
            return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _click(clip.id),
                onSecondaryTapUp: (d) {
                  if (!m.multi) m.select(clip.id);
                  m.openOverlay(ContextMenu(clipId: clip.id, at: d.globalPosition));
                },
                child: item,
              ),
              if (i < clips.length - 1) const SizedBox(width: cardGap),
              if (i == layout.hairlineAfter) ...[
                Container(
                  key: const ValueKey('pinned-hairline'),
                  width: 1,
                  height: cardHeight - 56,
                  margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 28),
                  color: c.ink(c.hl),
                ),
                const SizedBox(width: cardGap),
              ],
            ]);
          },
        )),
        _ScrollThumb(metrics: _metrics, panelWidth: widget.panelWidth),
      ]),
    );
  }
}

/// The 3 px horizontal thumb under the strip (X§2.5), shown only when the
/// strip overflows.
class _ScrollThumb extends StatelessWidget {
  const _ScrollThumb({required this.metrics, required this.panelWidth});
  final ValueListenable<ScrollMetrics?> metrics;
  final double panelWidth;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    return Positioned.fill(
      child: IgnorePointer(
        child: ValueListenableBuilder<ScrollMetrics?>(
          valueListenable: metrics,
          builder: (context, p, _) {
            if (p == null || !p.hasContentDimensions || p.maxScrollExtent <= 0) return const SizedBox.shrink();
            final w = (panelWidth * 0.24).roundToDouble();
            final track = math.max(0.0, panelWidth - 24 - w);
            return Stack(children: [
              Positioned(
                left: 12 + track * (p.pixels / p.maxScrollExtent).clamp(0.0, 1.0),
                bottom: 3,
                child: Container(
                  key: const ValueKey('scroll-thumb'),
                  width: w,
                  height: 3,
                  decoration: BoxDecoration(color: c.ink(0.28), borderRadius: BorderRadius.circular(2)),
                ),
              ),
            ]);
          },
        ),
      ),
    );
  }
}
