import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../data/clip.dart';
import '../../data/clippy_db.dart';
import '../../ui/glyphs.dart';
import '../../ui/primitives.dart';
import '../../ui/tokens.dart';
import '../clip_image.dart';
import '../clip_meta.dart';
import 'card_body.dart' show MaskedSecret, codeLine, splitLines;
import 'clip_card.dart';
import 'hover_bar.dart';
import 'highlight.dart' as hl;

/// The stage's type-specific secondary action (X§3.2.2, plan 2a Calls 2–5).
enum StageSecondaryKind { open, edit, copyOnly, detail }

({String label, String keys, StageSecondaryKind kind})? stageSecondaryFor(ContentType t) => switch (t) {
      ContentType.link => (label: 'Open link', keys: 'Ctrl O', kind: StageSecondaryKind.open),
      ContentType.text || ContentType.code => (label: 'Edit', keys: 'Ctrl E', kind: StageSecondaryKind.edit),
      ContentType.image || ContentType.file => (label: 'Open', keys: 'Ctrl O', kind: StageSecondaryKind.open),
      // Colour detail (S4) holds Copy HEX and the 1–4 keys; in the list a
      // digit types into the search, so the stage offers the detail itself.
      ContentType.color => (label: 'Details', keys: 'Space', kind: StageSecondaryKind.detail),
      ContentType.emoji => (label: 'Copy only', keys: 'Ctrl ↵', kind: StageSecondaryKind.copyOnly),
    };

class StageActions {
  const StageActions({required this.onPaste, this.secondary, this.send});
  final VoidCallback onPaste;
  final ({String label, String keys, VoidCallback run})? secondary;

  /// "Send to `<phone>`": null until a phone is paired (M5).
  final ({String label, VoidCallback run})? send;
}

const stageHeight = cardHeight;

/// The selected clip, expanded in place (design extract §3.2.2): an
/// inverted Bone surface with the clip large and its actions inline.
class Stage extends StatefulWidget {
  const Stage({
    super.key,
    required this.db,
    required this.clip,
    required this.query,
    required this.width,
    required this.actions,
    required this.bar,
    this.hovered = false,
    this.now,
    this.height = stageHeight,
    this.masked = false,
  });

  /// A secret not revealed (plan 3 Call 4).
  final bool masked;

  final ClippyDb db;
  final ClipSummary clip;
  final String query;
  final double width, height;
  final StageActions actions;

  /// The hover bar's actions: on mouse-over the stage shows the bar too, so
  /// favourite, pin and delete stay reachable by mouse (Call 9).
  final ClipCardActions bar;
  final bool hovered;
  final DateTime? now;

  @override
  State<Stage> createState() => _StageState();
}

class _StageState extends State<Stage> {
  bool _pointer = false;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    final clip = widget.clip;
    final ink = c.stagefg;
    final media = _media(context, c);
    return MouseRegion(
      onEnter: (_) => setState(() => _pointer = true),
      onExit: (_) => setState(() => _pointer = false),
      child: SizedBox(
        width: widget.width,
        height: widget.height,
        child: Stack(clipBehavior: Clip.none, children: [
          Positioned.fill(
            child: Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(color: c.stage, borderRadius: BorderRadius.circular(8)),
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                ?media,
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 14),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      _meta(c, ink),
                      const SizedBox(height: 10),
                      Expanded(child: ClipRect(child: Align(alignment: Alignment.topLeft, child: _content(c, ink)))),
                      _actions(c, ink),
                    ]),
                  ),
                ),
              ]),
            ),
          ),
          if (c.stagering.a > 0)
            Positioned(
              left: -4,
              top: -4,
              right: -4,
              bottom: -4,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                      border: Border.all(color: c.stagering, width: 2), borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
          if (widget.hovered || _pointer) Positioned(right: 8, bottom: 8, child: HoverBar(clip: clip, actions: widget.bar)),
        ]),
      ),
    );
  }

  Widget _meta(ClippyColors c, Color ink) {
    final clip = widget.clip;
    final phone = clip.sourceDeviceName;
    final mark = phone == null ? appMark(clip.sourceApp) : null;
    final parts = [
      ?(phone ?? mark?.name),
      relativeTime(clip.createdAt, widget.now ?? DateTime.now()),
      if (clip.type == ContentType.link) ?splitUrl(clip.preview)?.domain,
    ];
    return SizedBox(
      height: 20,
      child: Row(children: [
        if (mark != null) ...[AppTile(mark: mark, size: 20), const SizedBox(width: 8)],
        if (phone != null) ...[GlyphIcon(Glyph.phone, size: 14, color: ink), const SizedBox(width: 8)],
        Expanded(
          child: Text(parts.join(' · '),
              maxLines: 1, overflow: TextOverflow.ellipsis, style: ClippyText.sans(13, color: ink.withValues(alpha: 0.72))),
        ),
        if (clip.isFavorite) GlyphIcon(Glyph.star, size: 14, color: ink, filled: true),
      ]),
    );
  }

  Widget _content(ClippyColors c, Color ink) {
    if (widget.masked) return MaskedSecret(colours: c, ink: ink);
    final clip = widget.clip;
    final match = TextStyle(background: Paint()..color = ink.withValues(alpha: 0.15), color: ink);
    final soft = ink.withValues(alpha: 0.68);
    switch (clip.type) {
      case ContentType.link:
        final u = splitUrl(clip.preview);
        final domain = u?.domain ?? clip.preview;
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text.rich(
            TextSpan(children: highlight(domain,
                ClippyText.sans(28, height: 33, weight: FontWeight.w600, color: ink).copyWith(letterSpacing: -0.28), match)),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 8),
          Text.rich(
            TextSpan(children: highlight('$domain${u?.path ?? ''}', ClippyText.mono(12, height: 18, color: soft), match)),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
        ]);
      case ContentType.text:
        return Text.rich(TextSpan(children: highlight(clip.preview, ClippyText.sans(20, height: 28, color: ink), match)),
            maxLines: 6, overflow: TextOverflow.ellipsis);
      case ContentType.code:
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final line in splitLines(clip.preview).take(7)) codeLine(line, ClippyText.mono(15, height: 24), ink, soft),
        ]);
      case ContentType.image:
        final size = widget.db.imageSize(clip.id);
        final generated = RegExp(r'^Image \d+×\d+$').hasMatch(clip.preview);
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(generated ? 'Image' : clip.preview,
              maxLines: 3, overflow: TextOverflow.ellipsis,
              style: ClippyText.sans(18, height: 24, weight: FontWeight.w600, color: ink)),
          if (size != null) ...[
            const SizedBox(height: 4),
            Text('${size.width} × ${size.height}', style: ClippyText.sans(12, tabular: true, color: soft)),
          ],
        ]);
      case ContentType.color:
        return Text(clip.preview.trim(),
            maxLines: 1, overflow: TextOverflow.ellipsis,
            style: ClippyText.mono(28, height: 33, weight: FontWeight.w600, color: ink));
      case ContentType.file:
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          GlyphIcon(Glyph.file, size: 28, color: soft),
          const SizedBox(height: 8),
          Text(clip.preview, maxLines: 3, overflow: TextOverflow.ellipsis,
              style: ClippyText.sans(18, height: 24, weight: FontWeight.w600, color: ink)),
          const SizedBox(height: 4),
          Text(fileLabel(clip.byteSize, clip.mime, clip.preview), style: ClippyText.sans(12, tabular: true, color: soft)),
        ]);
      case ContentType.emoji:
        return const SizedBox.shrink(); // the glyph is in the media box (Call 3)
    }
  }

  List<InlineSpan> highlight(String text, TextStyle base, TextStyle match) =>
      hl.highlight(text, widget.query, base, base.merge(match));

  Widget _actions(ClippyColors c, Color ink) {
    final a = widget.actions;
    final big = widget.clip.type == ContentType.image || widget.clip.type == ContentType.file;
    return Row(children: [
      PrimaryBtn('Paste', keys: '↵', height: 30, background: c.stagebtn, foreground: c.stagebtnfg, onPressed: a.onPaste),
      if (a.secondary != null) ...[
        const SizedBox(width: 4),
        // Shares what's left with Send 2:3, roughly their lengths.
        Flexible(
            flex: 2,
            child: _StageBtn(label: a.secondary!.label, keys: a.secondary!.keys, ink: ink, onPressed: a.secondary!.run)),
      ],
      if (a.send != null) ...[
        const SizedBox(width: 4),
        Flexible(
          flex: 3,
          child: _StageBtn(label: big ? '${a.send!.label} · up to 10 MB' : a.send!.label, keys: 'Ctrl Shift S', ink: ink,
              onPressed: a.send!.run),
        ),
      ],
    ]);
  }

  Widget? _media(BuildContext context, ClippyColors c) {
    final clip = widget.clip;
    switch (clip.type) {
      case ContentType.image:
        final size = widget.db.imageSize(clip.id);
        final aspect = size != null && size.height > 0
            ? size.width / size.height
            : (clip.thumbWidth ?? 1) / math.max(1, clip.thumbHeight ?? 1);
        // CSS round(min(ar × H, 340)); a sliver of at least 48 px for 1×10000 shots.
        final w = (aspect * widget.height).clamp(48.0, 340.0).roundToDouble();
        final dpr = MediaQuery.devicePixelRatioOf(context);
        return Container(
          key: const ValueKey('stage-media'),
          width: w,
          color: const Color(0x1A000000),
          child: clip.hasThumbnail
              ? Image(
                  image: clipThumbnail(widget.db, clip.id, w, widget.height, dpr),
                  width: double.infinity,
                  height: double.infinity,
                  fit: BoxFit.contain,
                  gaplessPlayback: true,
                  errorBuilder: (context, error, stack) => const SizedBox.shrink(),
                )
              : null,
        );
      case ContentType.color:
        return Container(key: const ValueKey('stage-media'), width: 200, color: parseCssColor(clip.preview));
      case ContentType.emoji:
        return Container(
          key: const ValueKey('stage-media'),
          width: 200,
          color: const Color(0x0F000000),
          alignment: Alignment.center,
          child: Text(clip.preview.trim(),
              maxLines: 1, style: const TextStyle(fontSize: 72, height: 1, fontFamilyFallback: ['Noto Color Emoji'])),
        );
      default:
        return null;
    }
  }
}

/// A text button drawn in the stage's ink.
class _StageBtn extends StatelessWidget {
  const _StageBtn({required this.label, required this.keys, required this.ink, required this.onPressed});
  final String label, keys;
  final Color ink;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Pressable(
        onPressed: onPressed,
        builder: (context, hover) => Container(
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(color: hover ? ink.withValues(alpha: 0.06) : null, borderRadius: BorderRadius.circular(4)),
          child: Center(
            widthFactor: 1,
            child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic, children: [
              Flexible(
                  child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: ClippyText.sans(13, color: ink))),
              const SizedBox(width: 6),
              Text(keys, style: ClippyText.sans(12, color: ink.withValues(alpha: 0.6))),
            ]),
          ),
        ),
      );
}
