import 'package:flutter/material.dart';

import '../../data/clip.dart';
import '../../data/clippy_db.dart';
import '../../links/favicon_colour.dart';
import '../../ui/glyphs.dart';
import '../../ui/tokens.dart';
import '../clip_image.dart';
import '../clip_meta.dart';
import 'highlight.dart';

/// A card's body under its band, per clip type (design extract §4). [height]
/// is the body's height (224 in Cards).
class CardBody extends StatelessWidget {
  const CardBody({super.key, required this.db, required this.clip, required this.query, required this.width,
      required this.height, this.emojiSize = 72, this.masked = false});

  /// A secret: dots and the caption, never the content (X§3.2.1).
  final bool masked;

  /// 72 in Cards, 44 in Mosaic (X§3.3).
  final double emojiSize;

  final ClippyDb db;
  final ClipSummary clip;
  final String query;
  final double width, height;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    final match = TextStyle(background: Paint()..color = c.ink(0.22), color: c.fg);
    if (masked) return _padded(MaskedSecret(colours: c));
    return switch (clip.type) {
      ContentType.image => _image(context, c),
      ContentType.color => _colour(c),
      ContentType.emoji => Center(
          child: Text(clip.preview.trim(),
              maxLines: 1, style: TextStyle(fontSize: emojiSize, height: 1, fontFamilyFallback: const ['Noto Color Emoji']))),
      ContentType.code => _padded(_code(c)),
      ContentType.link => _padded(_link(c, match)),
      ContentType.file => _padded(_file(c)),
      ContentType.text => _padded(RichText(
          key: const ValueKey('text-body'),
          maxLines: ((height - 24) / 22).floor(),
          overflow: TextOverflow.ellipsis,
          text: TextSpan(children: _hl(clip.preview, ClippyText.sans(15, height: 22, color: c.fg), match)),
        )),
    };
  }

  /// Search matches in [base]'s font, marked with [match] (X§2.5).
  List<InlineSpan> _hl(String text, TextStyle base, TextStyle match) => highlight(text, query, base, base.merge(match));

  Widget _padded(Widget child) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Align(alignment: Alignment.topLeft, child: child));

  Widget _code(ClippyColors c) {
    final lines = splitLines(clip.preview);
    final n = ((height - 24) / 21).floor();
    return Column(key: const ValueKey('code-body'), crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final line in lines.take(n)) codeLine(line, ClippyText.mono(13, height: 21), c.fg, c.ink(c.t2)),
    ]);
  }

  Widget _link(ClippyColors c, TextStyle match) {
    final u = splitUrl(clip.preview);
    final domain = u?.domain ?? clip.preview;
    final path = u?.path ?? '';
    final title = clip.previewTitle;
    if (title != null) {
      // Previews on (X§3.2.1): the favicon-colour tile, the domain at 12,
      // then the page title at 16/22/500.
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          FaviconTile(
              db: db,
              clipId: clip.id,
              hasFavicon: clip.hasFavicon,
              letter: domain.isEmpty ? '?' : domain[0].toUpperCase(),
              size: 24,
              radius: 5,
              fallback: c.ink(0.12),
              fallbackInk: c.ink(0.9)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(domain, maxLines: 1, overflow: TextOverflow.ellipsis, style: ClippyText.sans(12, color: c.ink(c.t3))),
          ),
        ]),
        const SizedBox(height: 8),
        Text.rich(
          TextSpan(children: _hl(title, ClippyText.sans(16, height: 22, weight: FontWeight.w500, color: c.fg), match)),
          key: const ValueKey('link-title'),
          maxLines: ((height - 56) / 22).floor().clamp(1, 12),
          overflow: TextOverflow.ellipsis,
        ),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Container(
          width: 24,
          height: 24,
          decoration: BoxDecoration(color: c.ink(0.12), borderRadius: BorderRadius.circular(5)),
          alignment: Alignment.center,
          child: Text(domain.isEmpty ? '?' : domain[0].toUpperCase(),
              style: ClippyText.sans(14, weight: FontWeight.w600, color: c.ink(0.9))),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text.rich(
              TextSpan(children: _hl(domain, ClippyText.sans(15, weight: FontWeight.w500, color: c.fg), match)),
              maxLines: 1,
              overflow: TextOverflow.ellipsis),
        ),
      ]),
      if (path.isNotEmpty) ...[
        const SizedBox(height: 8),
        RichText(
          key: const ValueKey('link-path'),
          maxLines: ((height - 56) / 20).floor(),
          overflow: TextOverflow.ellipsis,
          text: TextSpan(children: _hl(path, ClippyText.mono(13, height: 20, color: c.ink(c.t2)), match)),
        ),
      ],
    ]);
  }

  // The name takes the lines the card has room for: 1 to 3 (X§4); a small
  // Mosaic card drops the glyph too.
  Widget _file(ClippyColors c) {
    final roomy = height >= 160;
    final lines = ((height - 24 - (roomy ? 38 : 0) - 20) / 21).floor().clamp(1, 3);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (roomy) ...[GlyphIcon(Glyph.file, size: 28, color: c.ink(c.t2)), const SizedBox(height: 10)],
        Text(clip.preview,
            maxLines: lines,
            overflow: TextOverflow.ellipsis,
            style: ClippyText.sans(15, height: 21, weight: FontWeight.w500, color: c.fg)),
        const SizedBox(height: 4),
        Text(fileLabel(clip.byteSize, clip.mime, clip.preview), style: ClippyText.sans(12, tabular: true, color: c.ink(c.t3))),
      ]);
  }

  Widget _colour(ClippyColors c) {
    final colour = parseCssColor(clip.preview);
    return Container(
      key: const ValueKey('color-body'),
      decoration: BoxDecoration(color: colour),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      alignment: Alignment.bottomLeft,
      child: Text(clip.preview.trim(),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: ClippyText.mono(15, weight: FontWeight.w500, color: colour == null ? c.fg : inkOn(colour))),
    );
  }

  Widget _image(BuildContext context, ClippyColors c) {
    final placeholder = SizedBox.expand(key: const ValueKey('image-placeholder'), child: ColoredBox(color: c.ink(0.04)));
    if (!clip.hasThumbnail) return placeholder;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return ColoredBox(
      color: c.ink(0.04),
      child: Image(
        image: clipThumbnail(db, clip.id, width, height, dpr),
        width: double.infinity,
        height: double.infinity,
        fit: BoxFit.contain,
        gaplessPlayback: true,
        frameBuilder: (context, child, frame, sync) => frame == null && !sync ? placeholder : child,
        errorBuilder: (context, error, stack) => placeholder,
      ),
    );
  }
}

/// One source line: the head word at weight 500 in [head], the rest in
/// [rest], never wrapped (X§4, code).
Widget codeLine(String line, TextStyle style, Color head, Color rest) {
  // [\s\S] rather than `.`: a CR or U+2028 left in a line must not stop the
  // match (final review I3).
  final m = RegExp(r'^(\s*\S*)([\s\S]*)$').firstMatch(line)!;
  return RichText(
    maxLines: 1,
    softWrap: false,
    overflow: TextOverflow.ellipsis,
    text: TextSpan(children: [
      TextSpan(text: m[1], style: style.merge(TextStyle(
          color: head, fontWeight: FontWeight.w500, fontVariations: const [FontVariation('wght', 500)]))),
      TextSpan(text: m[2], style: style.copyWith(color: rest)),
    ]),
  );
}

/// Source lines, whatever the line ends: LF, CRLF, CR, U+2028, U+2029.
List<String> splitLines(String text) => text.split(RegExp('\r\n|[\n\r\u2028\u2029]'));

/// A masked secret's body (X§3.2.1): ten dots, then why and what it means.
class MaskedSecret extends StatelessWidget {
  const MaskedSecret({super.key, required this.colours, this.ink});
  final ClippyColors colours;

  /// The stage's ink when drawn there.
  final Color? ink;

  @override
  Widget build(BuildContext context) {
    final c = colours;
    final soft = ink?.withValues(alpha: 0.62) ?? c.ink(c.t3);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text('••••••••••', style: ClippyText.mono(18, color: ink ?? c.ink(c.t2)).copyWith(letterSpacing: 2)),
      const SizedBox(height: 10),
      Text('Hidden · Ctrl U to reveal', style: ClippyText.sans(12, height: 18, color: soft)),
      Text('Never syncs to your phone', style: ClippyText.sans(12, height: 18, color: soft)),
    ]);
  }
}
