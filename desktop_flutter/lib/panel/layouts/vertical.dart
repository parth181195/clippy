import 'package:flutter/material.dart';

import '../../data/clippy_db.dart';
import '../../ui/tokens.dart';
import '../panel_callbacks.dart';
import '../panel_model.dart';
import 'interactions.dart';
import 'layout.dart';
import 'list_row.dart';

/// The column's row: 36 inner (X§3.12), scaled with the density.
double verticalRowHeight(Density d) => (36 * densityScale(d)).roundToDouble();

/// The hairline after the pinned rows: 1 px with 6 px margins.
const _hairlineExtent = 13.0;
const _pad = 6.0;

/// Labels middle-truncate to this many characters (X§3.12).
const verticalLabelBudget = 40;

/// The Vertical column (design extract §3.12, P03-09): the panel docked left
/// or right, whatever the layout setting (plan 2b Call 9). One row per clip;
/// the selected row inverts and opens its capsule.
class Vertical extends StatefulWidget {
  const Vertical({super.key, required this.model, required this.db, required this.on, this.density = Density.comfortable});

  final PanelModel model;
  final ClippyDb db;
  final PanelCallbacks on;
  final Density density;

  @override
  State<Vertical> createState() => _VerticalState();
}

class _VerticalState extends State<Vertical> {
  final _scroll = ScrollController();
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
    _scroll.dispose();
    super.dispose();
  }

  void _onModel() {
    if (m.selectedId != _revealed) WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());
  }

  /// The last pinned index when the hairline follows it.
  int? get _hairlineAfter {
    final clips = m.clips;
    var last = -1;
    for (var i = 0; i < clips.length && clips[i].isPinned; i++) {
      last = i;
    }
    return last >= 0 && last < clips.length - 1 ? last : null;
  }

  /// Rows are a fixed height and only the selected one is taller, so the
  /// selected row's place is known without laying the list out.
  void _reveal() {
    if (!mounted || !_scroll.hasClients) return;
    _revealed = m.selectedId;
    final i = m.selectedIndex;
    if (i < 0) return;
    final rowH = verticalRowHeight(widget.density);
    final h = _hairlineAfter;
    final top = _pad + i * rowH + (h != null && i > h ? _hairlineExtent : 0);
    final bottom = top + rowH + (m.multi ? 0 : capsuleExtent);
    final p = _scroll.position;
    var to = p.pixels;
    if (top - _pad < to) {
      to = top - _pad;
    } else if (bottom + _pad > to + p.viewportDimension) {
      to = bottom + _pad - p.viewportDimension;
    }
    if (to != p.pixels) _scroll.jumpTo(to.clamp(0, p.maxScrollExtent));
  }

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    final clips = m.clips;
    final chosen = m.chosen;
    final now = m.now();
    final hair = _hairlineAfter;
    final rowH = verticalRowHeight(widget.density);
    // Read once: the extent builder runs thousands of times a layout.
    final capsuleAt = m.multi ? -1 : m.selectedIndex;
    final count = clips.length + (hair == null ? 0 : 1);
    return RawScrollbar(
      controller: _scroll,
      thumbVisibility: true,
      thickness: 3,
      radius: const Radius.circular(1.5),
      crossAxisMargin: 3,
      mainAxisMargin: 12,
      thumbColor: c.ink(0.2),
      child: ListView.builder(
        controller: _scroll,
        padding: const EdgeInsets.symmetric(vertical: _pad, horizontal: 8),
        itemCount: count,
        // Exact extents: the list never corrects its offset when the
        // selected row (taller by its capsule) moves, and reveal is exact.
        itemExtentBuilder: (k, _) {
          if (k >= count) return null;
          if (hair != null && k == hair + 1) return _hairlineExtent;
          return rowH + ((hair != null && k > hair ? k - 1 : k) == capsuleAt ? capsuleExtent : 0);
        },
        itemBuilder: (context, k) {
          if (hair != null && k == hair + 1) {
            return Container(
              key: const ValueKey('pinned-hairline'),
              height: 1,
              margin: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
              color: c.ink(c.hl),
            );
          }
          final clip = clips[hair != null && k > hair ? k - 1 : k];
          final order = chosen.indexOf(clip.id);
          return ListRow(
            db: widget.db,
            clip: clip,
            query: m.query,
            now: now,
            selected: !m.multi && clip.id == m.selectedId,
            order: order >= 0 ? order + 1 : null,
            capsule: true,
            labelBudget: verticalLabelBudget,
            middleText: true,
            showSource: false,
            rowHeight: rowH,
            density: widget.density,
            masked: m.isMasked(clip),
            onTap: () => clickClip(m, clip.id),
            onSecondaryTap: (at) => openClipMenu(m, clip.id, at),
          );
        },
      ),
    );
  }
}
