import 'package:flutter/material.dart';

import '../../data/clip.dart';
import '../../data/clippy_db.dart';
import '../../ui/tokens.dart';
import '../panel_callbacks.dart';
import '../panel_model.dart';
import 'interactions.dart';
import 'layout.dart';
import 'list_row.dart';

/// The middle-truncation budget of a Sectioned row (X§3.3): with
/// colW = (w − 32 − 72) / 4, floor((colW − 150) / 7.4) characters.
int sectionedBudget(double panelWidth) => (((panelWidth - 32 - 72) / 4 - 150) / 7.4).floor();

/// A column's head: the name, then the count (X§3.3).
class SectionHead extends StatelessWidget {
  const SectionHead({super.key, required this.title, required this.count});
  final String title;
  final int count;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    return SizedBox(
      height: 24,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
          Text(title, style: ClippyText.sans(12, weight: FontWeight.w500, color: c.ink(c.t2))),
          const SizedBox(width: 8),
          Text('$count', style: ClippyText.sans(12, tabular: true, color: c.ink(c.t3))),
        ]),
      ),
    );
  }
}

typedef _Section = ({String title, List<ClipSummary> clips});

/// Sectioned (design extract §3.3, P03-12 changed on purpose): Pinned, Today,
/// Earlier and From phone side by side, or one Results column while
/// searching; each column scrolls on its own (plan 2b Call 6).
class Sectioned extends StatefulWidget {
  const Sectioned({
    super.key,
    required this.model,
    required this.db,
    required this.on,
    required this.panelWidth,
    this.density = Density.comfortable,
  });

  final PanelModel model;
  final ClippyDb db;
  final PanelCallbacks on;
  final double panelWidth;
  final Density density;

  @override
  State<Sectioned> createState() => _SectionedState();
}

class _SectionedState extends State<Sectioned> {
  final _scrolls = <String, ScrollController>{};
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
    for (final s in _scrolls.values) {
      s.dispose();
    }
    super.dispose();
  }

  void _onModel() {
    if (m.selectedId != _revealed) WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());
  }

  List<_Section> _sections() {
    final clips = m.clips;
    if (m.query.isNotEmpty || m.typeToken != null) return [(title: 'Results', clips: clips)];
    final now = m.now();
    bool today(ClipSummary c) {
      final d = DateTime.fromMillisecondsSinceEpoch(c.createdAt);
      return d.year == now.year && d.month == now.month && d.day == now.day;
    }

    final all = <_Section>[
      (title: 'Pinned', clips: [for (final c in clips) if (c.isPinned) c]),
      (title: 'Today', clips: [for (final c in clips) if (!c.isPinned && c.sourceDeviceName == null && today(c)) c]),
      (title: 'Earlier', clips: [for (final c in clips) if (!c.isPinned && c.sourceDeviceName == null && !today(c)) c]),
      (title: 'From phone', clips: [for (final c in clips) if (!c.isPinned && c.sourceDeviceName != null) c]),
    ];
    return [for (final s in all) if (s.clips.isNotEmpty) s];
  }

  ScrollController _scroll(String title) => _scrolls.putIfAbsent(title, ScrollController.new);

  /// Keeps the selected row in view in its column.
  void _reveal() {
    if (!mounted) return;
    _revealed = m.selectedId;
    final rowH = listRowHeight(widget.density);
    for (final s in _sections()) {
      final i = s.clips.indexWhere((c) => c.id == m.selectedId);
      if (i < 0) continue;
      final sc = _scroll(s.title);
      if (!sc.hasClients) return;
      final p = sc.position;
      final top = i * rowH, bottom = top + rowH;
      var to = p.pixels;
      if (top < to) {
        to = top;
      } else if (bottom > to + p.viewportDimension) {
        to = bottom - p.viewportDimension;
      }
      if (to != p.pixels) sc.jumpTo(to.clamp(0, p.maxScrollExtent));
      return;
    }
  }

  @override
  Widget build(BuildContext context) {
    final sections = _sections();
    final chosen = m.chosen;
    final now = m.now();
    final budget = sectionedBudget(widget.panelWidth);
    final rowH = listRowHeight(widget.density);
    Widget column(_Section s) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SectionHead(title: s.title, count: s.clips.length),
          Expanded(
            child: ListView.builder(
              controller: _scroll(s.title),
              itemExtent: rowH,
              itemCount: s.clips.length,
              itemBuilder: (context, i) {
                final clip = s.clips[i];
                final order = chosen.indexOf(clip.id);
                return ListRow(
                  db: widget.db,
                  clip: clip,
                  query: m.query,
                  now: now,
                  selected: !m.multi && clip.id == m.selectedId,
                  order: order >= 0 ? order + 1 : null,
                  labelBudget: budget,
                  density: widget.density,
                  onTap: () => clickClip(m, clip.id),
                  onSecondaryTap: (at) => openClipMenu(m, clip.id, at),
                );
              },
            ),
          ),
        ]);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var k = 0; k < 4; k++) ...[
          if (k > 0) const SizedBox(width: 24),
          Expanded(child: k < sections.length ? column(sections[k]) : const SizedBox.shrink()),
        ],
      ]),
    );
  }
}
