import 'package:flutter/material.dart';

import '../../data/clip.dart';
import '../../data/clippy_db.dart';
import '../../links/favicon_colour.dart';
import '../../ui/glyphs.dart';
import '../../ui/tokens.dart';
import '../cards/card_body.dart' show splitLines;
import '../cards/clip_card.dart' show AppTile;
import '../cards/highlight.dart';
import '../clip_image.dart';
import '../clip_meta.dart';
import '../header.dart' show typeName;
import 'layout.dart';

/// `mid(s, n)` from the design (X§3.3): the first ⌈(n−1)/2⌉ graphemes, "…",
/// then the last ones, so a URL keeps its domain and its last segment.
/// Graphemes, so an emoji sequence or a combined letter never splits.
String middleTruncate(String s, int n) {
  final g = s.characters;
  if (g.length <= n || n < 3) return s;
  final lead = ((n - 1) / 2).ceil();
  final trail = n - 1 - lead;
  return '${g.take(lead)}…${g.skip(g.length - trail)}';
}

/// A clip's size for the capsule and Spotlight's info (Call 7): bytes for
/// images and files, otherwise characters. Previews stop at 280, so a longer
/// text is counted from its content (one clip, the selected one).
String clipSize(ClippyDb db, ClipSummary clip) {
  switch (clip.type) {
    case ContentType.image || ContentType.file:
      return fileLabel(clip.byteSize, clip.mime, clip.preview).split(' · ').first;
    default:
      final n = clip.preview.length >= 280
          ? db.textLength(clip.id) ?? clip.preview.characters.length
          : clip.preview.characters.length;
      return n == 1 ? '1 character' : '$n characters';
  }
}

/// What the capsule adds under the selected row: a 16 px line and 10 below.
const capsuleExtent = 26.0;

/// A clip as one row (X§3.3 "List rows"): the leading slot, the label, the
/// star, the source and the time. Sectioned, Spotlight and Vertical share it.
class ListRow extends StatelessWidget {
  const ListRow({
    super.key,
    required this.db,
    required this.clip,
    required this.query,
    required this.now,
    required this.onTap,
    this.onSecondaryTap,
    this.selected = false,
    this.order,
    this.capsule = false,
    this.labelBudget,
    this.middleText = false,
    this.showSource = true,
    this.rowHeight,
    this.density = Density.comfortable,
    this.masked = false,
  });

  /// A secret not revealed: `••` and the caption (X§3.2.1).
  final bool masked;

  /// The 16 px source column; the Vertical column has none (X§3.12).
  final bool showSource;

  /// The line's height; [listRowHeight] by default, 36 inner in Vertical.
  final double? rowHeight;

  /// Text is end-truncated except in the column, where it's middle-truncated
  /// too (X§3.3).
  final bool middleText;

  final ClippyDb db;
  final ClipSummary clip;
  final String query;
  final DateTime now;
  final VoidCallback onTap;
  final void Function(Offset at)? onSecondaryTap;

  /// Inverted, like the stage.
  final bool selected;

  /// Its number in the multi-selection.
  final int? order;

  /// The Vertical column's line under the selected row (X§3.12).
  final bool capsule;

  /// Middle-truncate the label to this many characters (Vertical: 40);
  /// otherwise it ends in an ellipsis where it runs out of room.
  final int? labelBudget;
  final Density density;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    final ink = selected ? c.stagefg : c.fg;
    final soft = selected ? c.stagefg.withValues(alpha: 0.7) : c.ink(c.t3);
    final phone = clip.sourceDeviceName;
    final mark = phone == null ? appMark(clip.sourceApp) : null;
    final label = masked ? 'Hidden · Ctrl U to reveal' : _label();
    final mono = !masked && (clip.type == ContentType.code || clip.type == ContentType.color);
    final base = masked
        ? ClippyText.sans(14, color: selected ? soft : c.ink(c.t3))
        : mono
        ? ClippyText.mono(13, color: selected ? ink : c.ink(c.t2))
        : ClippyText.sans(14, color: selected ? ink : c.ink(c.t2));
    final match = base.merge(TextStyle(background: Paint()..color = ink.withValues(alpha: 0.18), color: ink));
    final line = Row(children: [
      SizedBox.square(
          dimension: 20,
          child: Center(
              child: masked ? Text('••', style: ClippyText.mono(11, color: soft)) : _leading(context, c, ink))),
      const SizedBox(width: 10),
      Expanded(
        child: Text.rich(TextSpan(children: masked ? [TextSpan(text: label, style: base)] : highlight(label, query, base, match)),
            maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      if (clip.isFavorite) ...[const SizedBox(width: 8), GlyphIcon(Glyph.star, size: 12, color: ink, filled: true)],
      if (order != null) ...[
        const SizedBox(width: 8),
        Container(
          width: 18,
          height: 18,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: c.ring, borderRadius: BorderRadius.circular(4)),
          child: Text('$order', style: ClippyText.sans(11, weight: FontWeight.w600, tabular: true, color: c.bg)),
        ),
      ],
      const SizedBox(width: 10),
      if (showSource)
        SizedBox(
          width: 16,
          child: Center(
            child: mark != null
                ? AppTile(mark: mark, size: 14)
                : phone != null
                    ? GlyphIcon(Glyph.phone, size: 12, color: ink.withValues(alpha: 0.62))
                    : null,
          ),
        ),
      SizedBox(
        width: 72,
        child: Text(relativeTime(clip.createdAt, now),
            textAlign: TextAlign.right, maxLines: 1, style: ClippyText.sans(12, tabular: true, color: soft)),
      ),
    ]);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onSecondaryTapUp: onSecondaryTap == null ? null : (d) => onSecondaryTap!(d.globalPosition),
      child: Container(
        key: const ValueKey('list-row'),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(color: selected ? c.stage : null, borderRadius: BorderRadius.circular(6)),
        // A foreground border, so it doesn't push the line in.
        foregroundDecoration: order != null && !selected
            ? BoxDecoration(borderRadius: BorderRadius.circular(6), border: Border.all(color: c.ring, width: 1.5))
            : null,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(height: rowHeight ?? listRowHeight(density), child: line),
          if (capsule && selected)
            Container(
              height: capsuleExtent,
              padding: const EdgeInsets.only(left: 30, bottom: 10),
              child: Row(children: [
                if (mark != null) ...[AppTile(mark: mark, size: 14), const SizedBox(width: 6)],
                Flexible(
                  child: Text(_capsule(mark?.name ?? phone),
                      maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: ClippyText.sans(12, tabular: true, color: ink.withValues(alpha: 0.7))),
                ),
              ]),
            ),
        ]),
      ),
    );
  }

  String _label() {
    final raw = switch (clip.type) {
      // The first line with words in it: a lone `{` says nothing.
      ContentType.code => () {
          final lines = splitLines(clip.preview).map((l) => l.trim()).where((l) => l.isNotEmpty);
          return lines.where((l) => RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(l)).firstOrNull ??
              lines.firstOrNull ??
              '';
        }(),
      // The real domain beside the page's own title, which could say
      // anything (final review, M3).
      ContentType.link when clip.previewTitle != null =>
        '${clip.previewTitle!} · ${splitUrl(clip.preview)?.domain ?? clip.preview}',
      ContentType.link => switch (splitUrl(clip.preview)) {
          final u? => '${u.domain}${u.path}',
          null => clip.preview,
        },
      _ => clip.preview.replaceAll(RegExp(r'\s+'), ' ').trim(),
    };
    final b = labelBudget;
    if (b == null || (clip.type == ContentType.text && !middleText)) return raw;
    return middleTruncate(raw, b);
  }

  /// Source, type and size; copy counts aren't stored (spec §6.1).
  String _capsule(String? source) => [?source, typeName(clip.type), clipSize(db, clip)].join(' · ');

  Widget _leading(BuildContext context, ClippyColors c, Color ink) {
    final soft = ink.withValues(alpha: 0.62);
    switch (clip.type) {
      case ContentType.link when clip.previewTitle != null:
        final domain = splitUrl(clip.preview)?.domain ?? clip.preview;
        return FaviconTile(
            db: db,
            clipId: clip.id,
            hasFavicon: clip.hasFavicon,
            letter: domain.isEmpty ? '?' : domain.characters.first.toUpperCase(),
            size: 18,
            fontSize: 11,
            fallback: selected ? c.stagefg.withValues(alpha: 0.14) : c.ink(0.12),
            fallbackInk: ink.withValues(alpha: 0.85));
      case ContentType.link:
        final domain = splitUrl(clip.preview)?.domain ?? clip.preview;
        return Container(
          width: 18,
          height: 18,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? c.stagefg.withValues(alpha: 0.14) : c.ink(0.12),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(domain.isEmpty ? '?' : domain.characters.first.toUpperCase(),
              style: ClippyText.sans(11, weight: FontWeight.w600, color: ink.withValues(alpha: 0.85))),
        );
      case ContentType.image:
        if (!clip.hasThumbnail) {
          return Container(width: 10, height: 20, color: c.ink(0.06));
        }
        final dpr = MediaQuery.devicePixelRatioOf(context);
        return ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: ColoredBox(
            color: c.ink(0.06),
            child: Image(image: clipThumbnail(db, clip.id, 20, 20, dpr), width: 20, height: 20, fit: BoxFit.contain),
          ),
        );
      case ContentType.color:
        return Container(
          key: const ValueKey('colour-dot'),
          width: 12,
          height: 12,
          decoration: BoxDecoration(shape: BoxShape.circle, color: parseCssColor(clip.preview) ?? c.ink(0.3)),
        );
      case ContentType.emoji:
        return Text(clip.preview.trim().characters.take(1).toString(),
            style: const TextStyle(fontSize: 15, height: 1, fontFamilyFallback: ['Noto Color Emoji']));
      case ContentType.file:
        return GlyphIcon(Glyph.file, size: 14, color: soft);
      case ContentType.code:
        final first = clip.preview.trimLeft();
        return Text(first.startsWith('{') || first.startsWith('[') ? '{}' : '>_',
            style: ClippyText.mono(11, color: soft));
      case ContentType.text:
        return Text('Aa', style: ClippyText.mono(11, color: soft));
    }
  }
}
