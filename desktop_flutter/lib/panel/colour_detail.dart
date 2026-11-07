import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/clip.dart';
import '../paste/paste_service.dart';
import '../ui/colour_math.dart';
import '../ui/primitives.dart';
import '../ui/tokens.dart';
import 'clip_meta.dart';
import 'panel_callbacks.dart';
import 'panel_model.dart';

/// Colour detail (design extract §3.8, S4; P07-01–P07-07): the swatch, the
/// four formats (1–4 copy), the shades, contrast on black and white, and
/// Copy as. Esc goes back to the clips; Enter pastes the colour clip.
class ColourDetail extends StatefulWidget {
  const ColourDetail({super.key, required this.model, required this.clip, required this.on, this.vertical = false});
  final PanelModel model;
  final ClipSummary clip;
  final PanelCallbacks on;

  /// Docked: the four parts stack and scroll down the column, the swatch
  /// across it (plan 8 Call 5).
  final bool vertical;

  @override
  State<ColourDetail> createState() => _ColourDetailState();
}

class _ColourDetailState extends State<ColourDetail> {
  final _focus = FocusNode(debugLabel: 'colour-detail');
  int _row = 0; // the format last copied: S4 marks the first

  PanelModel get m => widget.model;

  @override
  void initState() {
    super.initState();
    m.addListener(_refocus);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    m.removeListener(_refocus);
    _focus.dispose();
    super.dispose();
  }

  /// The palette or a menu closing hands the keys back here.
  void _refocus() {
    if (m.overlay == null && !_focus.hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && m.overlay == null) _focus.requestFocus();
      });
    }
  }

  Future<void> _copy(String name, String value) async {
    await widget.on.copyText?.call(value);
    m.showToast('Copied $name $value');
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    final k = e.logicalKey;
    final colour = parseCssColor(widget.clip.preview);
    if (colour == null) return KeyEventResult.ignored;
    final f = colourFormats(colour);
    const digits = [LogicalKeyboardKey.digit1, LogicalKeyboardKey.digit2, LogicalKeyboardKey.digit3, LogicalKeyboardKey.digit4];
    final i = digits.indexOf(k);
    if (i >= 0 && !keys.isControlPressed) {
      setState(() => _row = i);
      final (name, value) = [('HEX', f.hex), ('RGB', f.rgb), ('HSL', f.hsl), ('OKLCH', f.oklch)][i];
      _copy(name, value);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.escape) {
      m.closeColour();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) {
      widget.on.paste(widget.clip.id, PasteMode.normal);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.keyK && keys.isControlPressed) {
      m.openOverlay(Palette(clipId: widget.clip.id));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    final colour = parseCssColor(widget.clip.preview) ?? const Color(0xFF000000);
    final f = colourFormats(colour);
    final formats = [('HEX', f.hex), ('RGB', f.rgb), ('HSL', f.hsl), ('OKLCH', f.oklch)];
    Widget label(String s, {double height = 24}) => SizedBox(
        height: height,
        child: Align(alignment: Alignment.centerLeft, child: Text(s, style: ClippyText.sans(12, color: c.ink(c.t3)))));
    final onSwatch = contrastRatio(colour, const Color(0xFFFFFFFF)) >= contrastRatio(colour, const Color(0xFF16161F))
        ? const Color(0xFFFFFFFF)
        : const Color(0xFF16161F);
    final mark = appMark(widget.clip.sourceApp);
    final source = widget.clip.sourceDeviceName ?? mark?.name;
    final when = relativeTime(widget.clip.createdAt, m.now());

    Widget tile(String name, Color bg, Color fg) {
      final r = contrastRatio(colour, bg);
      return Container(
        width: 168,
        height: 72,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: c.ink(c.hl)),
        ),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Aa', style: ClippyText.sans(20, height: 24, weight: FontWeight.w600, color: colour)),
          Text('$name · ${r.toStringAsFixed(1)}:1 · ${contrastGrade(r)}',
              maxLines: 2, overflow: TextOverflow.ellipsis, style: ClippyText.sans(12, height: 16, tabular: true, color: fg)),
        ]),
      );
    }

    final vertical = widget.vertical;
    // 1. The swatch, with the HEX and where it came from (P07-01).
    final swatch = Container(
      key: const ValueKey('colour-swatch'),
      width: vertical ? double.infinity : 220,
      height: vertical ? 140 : 256,
      padding: const EdgeInsets.all(14),
      alignment: Alignment.bottomLeft,
      decoration: BoxDecoration(color: colour, borderRadius: BorderRadius.circular(4)),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(f.hex, style: ClippyText.mono(18, weight: FontWeight.w600, color: onSwatch)),
        Text([if (source != null) 'from $source', when].join(' · '),
            style: ClippyText.sans(12, color: onSwatch.withValues(alpha: 0.72))),
      ]),
    );
    // 2. Formats.
    final formatList = SizedBox(
      width: vertical ? null : 320,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        label('Formats · press 1–4 to copy'),
        for (final (i, (name, value)) in formats.indexed)
          Pressable(
            key: ValueKey('format-$name'),
            onPressed: () {
              setState(() => _row = i);
              _copy(name, value);
            },
            builder: (context, hover) => Container(
              height: 40,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: i == _row ? c.ink(c.sf) : (hover ? c.ink(0.04) : null),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: i == _row ? c.sel : const Color(0x00000000)),
              ),
              child: Row(children: [
                SizedBox(width: 12, child: Text('${i + 1}', style: ClippyText.sans(12, color: c.ink(c.t3)))),
                const SizedBox(width: 12),
                SizedBox(width: 56, child: Text(name, style: ClippyText.sans(12, color: c.ink(c.t3)))),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ClippyText.mono(14, color: i == _row ? c.fg : c.ink(c.t2))),
                ),
              ]),
            ),
          ),
      ]),
    );
    // 3. Shades and contrast.
    final shadesAndContrast = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      label('Shades', height: 18),
      const SizedBox(height: 6),
      Row(children: [
        for (final (i, s) in shades(colour).indexed) ...[
          if (i > 0) const SizedBox(width: 4),
          Pressable(
            key: ValueKey('shade-${hexOf(s.colour)}'),
            onPressed: () => _copy('HEX', hexOf(s.colour)),
            builder: (context, hover) => Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(color: s.colour, borderRadius: BorderRadius.circular(4)),
              foregroundDecoration: s.self
                  ? BoxDecoration(
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: c.sel, strokeAlign: BorderSide.strokeAlignOutside + 2))
                  : null,
            ),
          ),
        ],
      ]),
      const SizedBox(height: 12),
      label('Contrast', height: 18),
      const SizedBox(height: 6),
      Row(children: [
        tile('On black', const Color(0xFF000000), const Color(0xFFECECF1)),
        const SizedBox(width: 8),
        tile('On white', const Color(0xFFFFFFFF), const Color(0xFF222222)),
      ]),
    ]);
    // 4. Copy as, then Pick another (P07-07).
    final copyAsList = SizedBox(
      width: vertical ? null : 360,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        label('Copy as', height: 18),
        for (final (name, value) in copyAs(colour))
          Pressable(
            onPressed: () => _copy(name, value),
            builder: (context, hover) => SizedBox(
              height: 34,
              child: Row(children: [
                SizedBox(width: 64, child: Text(name, style: ClippyText.sans(12, color: c.ink(c.t3)))),
                Expanded(
                  child: Text(value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ClippyText.mono(13, color: hover ? c.fg : c.ink(c.t2))),
                ),
              ]),
            ),
          ),
        if (widget.on.pickColour case final pick?) ...[
          const SizedBox(height: 8),
          TextBtn('Pick another', onPressed: pick),
        ],
      ]),
    );
    final parts = [swatch, formatList, shadesAndContrast, copyAsList];
    return Focus(
      focusNode: _focus,
      onKeyEvent: _onKey,
      child: vertical
          ? SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (final (i, part) in parts.indexed) ...[if (i > 0) const SizedBox(height: 16), part],
              ]),
            )
          : SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (final (i, part) in parts.indexed) ...[if (i > 0) const SizedBox(width: 32), part],
              ]),
            ),
    );
  }
}
