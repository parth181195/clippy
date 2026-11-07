import 'package:flutter/material.dart';

import '../../data/clip.dart';
import '../../data/clippy_db.dart';
import '../../links/favicon_colour.dart';
import '../../ui/glyphs.dart';
import '../../ui/primitives.dart';
import '../../ui/tokens.dart';
import '../cards/card_body.dart' show MaskedSecret, codeLine, splitLines;
import '../cards/highlight.dart';
import '../clip_image.dart';
import '../clip_meta.dart';
import '../header.dart' show typeName;
import '../panel_callbacks.dart';
import '../panel_model.dart';
import '../send_to_phone.dart';
import '../sync_caption.dart' show agoText;
import 'interactions.dart';
import 'layout.dart';
import 'list_row.dart';

/// Spotlight's list width (X§3.3).
const spotlightListWidth = 520.0;
const spotlightInfoWidth = 380.0;

/// One line of the info block: the key 96 wide, then the value (X§3.3).
class InfoRow extends StatelessWidget {
  const InfoRow({super.key, required this.label, required this.value, this.warn = false});
  final String label, value;
  final bool warn;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    return SizedBox(
      height: 20,
      child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
        SizedBox(width: 96, child: Text(label, style: ClippyText.sans(12, color: c.ink(c.t3)))),
        Expanded(
          child: Text(value,
              maxLines: 1, overflow: TextOverflow.ellipsis,
              style: ClippyText.sans(13, height: 20, tabular: true, color: warn ? c.warnt : c.ink(c.t2))),
        ),
      ]),
    );
  }
}

/// Spotlight (design extract §3.3, P03-11 changed on purpose): the list, the
/// selected clip large on the inverted surface, and its information with
/// Paste and the type's secondary. Copy counts, first and last copied and
/// delivery aren't stored, so those rows aren't shown (plan 2b Call 7).
class Spotlight extends StatefulWidget {
  const Spotlight({super.key, required this.model, required this.db, required this.on, this.density = Density.comfortable});

  final PanelModel model;
  final ClippyDb db;
  final PanelCallbacks on;
  final Density density;

  @override
  State<Spotlight> createState() => _SpotlightState();
}

class _SpotlightState extends State<Spotlight> {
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

  void _reveal() {
    if (!mounted) return;
    _revealed = m.selectedId;
    final i = m.selectedIndex;
    if (i >= 0) revealRow(_scroll, i, listRowHeight(widget.density));
  }

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    final clips = m.clips;
    final chosen = m.chosen;
    final now = m.now();
    final selected = m.selected;
    return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        key: const ValueKey('spotlight-list'),
        width: spotlightListWidth,
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(border: Border(right: BorderSide(color: c.ink(c.hl)))),
        child: ListView.builder(
          controller: _scroll,
          itemExtent: listRowHeight(widget.density),
          itemCount: clips.length,
          itemBuilder: (context, i) {
            final clip = clips[i];
            final order = chosen.indexOf(clip.id);
            return ListRow(
              db: widget.db,
              clip: clip,
              query: m.query,
              now: now,
              selected: !m.multi && clip.id == m.selectedId,
              order: order >= 0 ? order + 1 : null,
              density: widget.density,
              masked: m.isMasked(clip),
              onTap: () => clickClip(m, clip.id),
              onSecondaryTap: (at) => openClipMenu(m, clip.id, at),
            );
          },
        ),
      ),
      Expanded(
        child: selected == null
            ? const SizedBox.shrink()
            : GestureDetector(
                onSecondaryTapUp: (d) => openClipMenu(m, selected.id, d.globalPosition),
                child: Container(
                  key: const ValueKey('spotlight-detail'),
                  margin: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
                  padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 24),
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(color: c.stage, borderRadius: BorderRadius.circular(8)),
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 880),
                      child: m.isMasked(selected)
                          ? MaskedSecret(colours: c, ink: c.stagefg)
                          : _Detail(db: widget.db, clip: selected, query: m.query),
                    ),
                  ),
                ),
              ),
      ),
      Container(
        key: const ValueKey('spotlight-info'),
        width: spotlightInfoWidth,
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
        decoration: BoxDecoration(border: Border(left: BorderSide(color: c.ink(c.hl)))),
        child: selected == null ? null : _info(selected, now),
      ),
    ]);
  }

  Widget _info(ClipSummary clip, DateTime now) {
    final phone = clip.sourceDeviceName;
    final source = phone ?? appMark(clip.sourceApp)?.name;
    final a = stageActions(m, widget.on, clip);
    final secondary = a.secondary;
    final rows = [
      if (source != null) InfoRow(label: 'Source', value: source),
      InfoRow(label: 'Type', value: '${typeName(clip.type)} · ${clipSize(widget.db, clip)}'),
      InfoRow(label: 'Copied', value: relativeTime(clip.createdAt, now)),
      if (phoneRow(widget.on, clip, (ms) => agoText(ms, now)) case final r?)
        InfoRow(key: const ValueKey('phone-row'), label: 'Phone', value: r.text, warn: r.warn),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final (i, r) in rows.indexed) ...[if (i > 0) const SizedBox(height: 6), r],
      const Spacer(),
      Row(children: [
        PrimaryBtn('Paste', keys: '↵', onPressed: a.onPaste),
        if (secondary != null) ...[
          const SizedBox(width: 8),
          Flexible(child: TextBtn(secondary.label, keys: secondary.keys, onPressed: secondary.run)),
        ],
      ]),
    ]);
  }
}

/// The selected clip, large, in the stage's ink (X§3.3 Detail).
class _Detail extends StatelessWidget {
  const _Detail({required this.db, required this.clip, required this.query});
  final ClippyDb db;
  final ClipSummary clip;
  final String query;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    final ink = c.stagefg;
    final soft = ink.withValues(alpha: 0.68);
    final match = TextStyle(background: Paint()..color = ink.withValues(alpha: 0.15), color: ink);
    List<InlineSpan> lit(String text, TextStyle base) => highlight(text, query, base, base.merge(match));
    return LayoutBuilder(builder: (context, box) {
      final h = box.maxHeight;
      switch (clip.type) {
        case ContentType.link when clip.previewTitle != null:
          // B4: the favicon tile and the domain, the page title, the URL.
          final domain = splitUrl(clip.preview)?.domain ?? clip.preview;
          return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              FaviconTile(
                  db: db,
                  clipId: clip.id,
                  hasFavicon: clip.hasFavicon,
                  letter: domain.isEmpty ? '?' : domain.characters.first.toUpperCase(),
                  size: 24,
                  fallback: const Color(0xFF232323),
                  fallbackInk: const Color(0xFFFFFFFF)),
              const SizedBox(width: 10),
              Flexible(
                child: Text(domain,
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: ClippyText.sans(14, color: ink.withValues(alpha: 0.72))),
              ),
            ]),
            const SizedBox(height: 12),
            Text.rich(
              TextSpan(children: lit(clip.previewTitle!,
                  ClippyText.sans(28, height: 34, weight: FontWeight.w600, color: ink).copyWith(letterSpacing: -0.28))),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 12),
            Text.rich(TextSpan(children: lit(clip.preview, ClippyText.mono(13, height: 20, color: soft))),
                maxLines: 2, overflow: TextOverflow.ellipsis),
          ]);
        case ContentType.link:
          final u = splitUrl(clip.preview);
          final domain = u?.domain ?? clip.preview;
          // No page titles without link previews (later milestone): the
          // domain stands as the title, as on the stage.
          return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              Container(
                width: 24,
                height: 24,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: const Color(0xFF232323), borderRadius: BorderRadius.circular(4)),
                child: Text(domain.isEmpty ? '?' : domain.characters.first.toUpperCase(),
                    style: ClippyText.sans(14, weight: FontWeight.w600, color: const Color(0xFFFFFFFF))),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text.rich(
                  TextSpan(children: lit(domain,
                      ClippyText.sans(28, height: 34, weight: FontWeight.w600, color: ink).copyWith(letterSpacing: -0.28))),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ]),
            const SizedBox(height: 12),
            Text.rich(TextSpan(children: lit(clip.preview, ClippyText.mono(13, height: 20, color: soft))),
                maxLines: ((h - 46) / 20).floor().clamp(1, 8), overflow: TextOverflow.ellipsis),
          ]);
        case ContentType.text:
          return Text.rich(TextSpan(children: lit(clip.preview, ClippyText.sans(20, height: 30, color: ink))),
              maxLines: (h / 30).floor().clamp(1, 20), overflow: TextOverflow.ellipsis);
        case ContentType.code:
          return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            for (final line in splitLines(clip.preview).take((h / 24).floor().clamp(1, 40)))
              codeLine(line, ClippyText.mono(15, height: 24), ink, soft),
          ]);
        case ContentType.image:
          final size = db.imageSize(clip.id);
          final dpr = MediaQuery.devicePixelRatioOf(context);
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: clip.hasThumbnail
                  ? Image(
                      image: clipThumbnail(db, clip.id, box.maxWidth, h - 28, dpr),
                      fit: BoxFit.contain,
                      alignment: Alignment.topLeft,
                      gaplessPlayback: true,
                      errorBuilder: (context, error, stack) => const SizedBox.shrink(),
                    )
                  : const SizedBox.shrink(),
            ),
            const SizedBox(height: 8),
            Text(size == null ? clip.preview : '${size.width} × ${size.height}',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: ClippyText.sans(13, tabular: true, color: soft)),
          ]);
        case ContentType.color:
          return Row(children: [
            Container(
              width: 120,
              height: 120,
              decoration: BoxDecoration(color: parseCssColor(clip.preview), borderRadius: BorderRadius.circular(8)),
            ),
            const SizedBox(width: 24),
            Expanded(
              child: Text(clip.preview.trim(),
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: ClippyText.mono(28, height: 34, weight: FontWeight.w600, color: ink)),
            ),
          ]);
        case ContentType.emoji:
          return Text(clip.preview.trim(),
              maxLines: 1, style: const TextStyle(fontSize: 72, height: 1, fontFamilyFallback: ['Noto Color Emoji']));
        case ContentType.file:
          return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            GlyphIcon(Glyph.file, size: 28, color: soft),
            const SizedBox(height: 12),
            Text(clip.preview,
                maxLines: 2, overflow: TextOverflow.ellipsis,
                style: ClippyText.sans(20, height: 28, weight: FontWeight.w600, color: ink)),
            const SizedBox(height: 4),
            Text(fileLabel(clip.byteSize, clip.mime, clip.preview), style: ClippyText.sans(13, tabular: true, color: soft)),
          ]);
      }
    });
  }
}
