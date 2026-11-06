import 'package:flutter/material.dart';

import 'glyphs.dart';
import 'tokens.dart';

/// Panel v2's small building blocks (PX-65, restyled): key hints, buttons,
/// icon buttons with tooltips, popovers and state dots. Every control shows
/// one focus style, a 2 px ring at offset 2, on keyboard focus only.

const focusRingKey = ValueKey('focus-ring');

/// A focusable, hoverable, pressable area. A click doesn't take focus (the
/// search field keeps it); Tab can, and then Enter or Space activate it.
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.onPressed,
    required this.builder,
    this.radius = 4,
  });

  final VoidCallback? onPressed;
  final Widget Function(BuildContext context, bool hovered) builder;
  final double radius;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _hover = false, _ring = false;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    final enabled = widget.onPressed != null;
    return FocusableActionDetector(
      enabled: enabled,
      mouseCursor: enabled
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onShowFocusHighlight: (v) => setState(() => _ring = v),
      onShowHoverHighlight: (v) => setState(() => _hover = v),
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) => widget.onPressed?.call(),
        ),
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onPressed,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            widget.builder(context, _hover && enabled),
            if (_ring)
              Positioned(
                left: -4,
                top: -4,
                right: -4,
                bottom: -4,
                child: IgnorePointer(
                  child: DecoratedBox(
                    key: focusRingKey,
                    decoration: BoxDecoration(
                      border: Border.all(color: c.ring, width: 2),
                      borderRadius: BorderRadius.circular(widget.radius + 4),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// "Paste ↵": a label, then its key in meta ink (footer, menus, sheet).
class KeyHint extends StatelessWidget {
  const KeyHint(
    this.label,
    this.keys, {
    super.key,
    this.primary = false,
    this.size = 12,
  });
  final String label;
  final String keys;
  final bool primary;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(
          label,
          style: ClippyText.sans(size, color: primary ? c.fg : c.ink(c.t2)),
        ),
        if (keys.isNotEmpty) ...[
          const SizedBox(width: 6),
          Text(
            keys,
            style: ClippyText.sans(size, tabular: true, color: c.ink(c.t3)),
          ),
        ],
      ],
    );
  }
}

/// A text button: 28 h, the label then its key (X§3.9 "Cancel Esc").
class TextBtn extends StatelessWidget {
  const TextBtn(
    this.label, {
    super.key,
    this.keys = '',
    this.onPressed,
    this.height = 28,
  });
  final String label;
  final String keys;
  final VoidCallback? onPressed;
  final double height;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    return Pressable(
      onPressed: onPressed,
      builder: (context, hover) => Container(
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: hover ? c.ink(0.06) : null,
          borderRadius: BorderRadius.circular(4),
        ),
        // As wide as its label, even where it may grow.
        child: Center(
          widthFactor: 1,
          child: Opacity(
            opacity: onPressed == null ? 0.5 : 1,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                // Gives way with an ellipsis where its row runs out of room.
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ClippyText.sans(13, color: c.ink(c.t2)),
                  ),
                ),
                if (keys.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  Text(keys, style: ClippyText.sans(12, color: c.ink(c.t3))),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The one filled button on a surface (X§3.9 "Save & paste Ctrl ↵").
class PrimaryBtn extends StatelessWidget {
  const PrimaryBtn(
    this.label, {
    super.key,
    this.keys = '',
    this.onPressed,
    this.height = 28,
    this.background,
    this.foreground,
  });
  final String label;
  final String keys;
  final VoidCallback? onPressed;
  final double height;

  /// The stage's own pair (`stagebtn`, `stagebtnfg`); `pri`/`prifg` otherwise.
  final Color? background, foreground;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    final fg = foreground ?? c.prifg;
    return Pressable(
      onPressed: onPressed,
      builder: (context, hover) => Container(
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: background ?? c.pri,
          borderRadius: BorderRadius.circular(4),
        ),
        alignment: Alignment.center,
        child: Opacity(
          opacity: onPressed == null ? 0.5 : (hover ? 0.88 : 1),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                label,
                style: ClippyText.sans(13, weight: FontWeight.w500, color: fg),
              ),
              if (keys.isNotEmpty) ...[
                const SizedBox(width: 6),
                Text(
                  keys,
                  style: ClippyText.sans(13, color: fg.withValues(alpha: 0.6)),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// The tooltip X§3.10 draws: pop surface, 12 px, the label then its key.
class KeyTooltip extends StatelessWidget {
  const KeyTooltip({
    super.key,
    required this.label,
    this.keys = '',
    required this.child,
  });
  final String label;
  final String keys;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    return Tooltip(
      waitDuration: const Duration(milliseconds: 500),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: c.pop,
        borderRadius: BorderRadius.circular(4),
        boxShadow: [
          BoxShadow(color: c.ink(0.14), spreadRadius: 1),
          const BoxShadow(
            color: Color(0x66000000),
            offset: Offset(0, 8),
            blurRadius: 24,
          ),
        ],
      ),
      richMessage: WidgetSpan(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label, style: ClippyText.sans(12, color: c.fg)),
            if (keys.isNotEmpty) ...[
              const SizedBox(width: 8),
              Text(keys, style: ClippyText.sans(12, color: c.ink(c.t3))),
            ],
          ],
        ),
      ),
      child: child,
    );
  }
}

/// A 32 × 32 icon button with a tooltip naming its key (P03-21, P03-26).
class IconBtn extends StatelessWidget {
  const IconBtn(
    this.glyph, {
    super.key,
    required this.tooltip,
    this.keys = '',
    this.onPressed,
    this.active = false,
    this.size = 32,
    this.height,
    this.radius = 4,
    this.glyphSize = 16,
  });
  final Glyph glyph;
  final String tooltip;
  final String keys;
  final VoidCallback? onPressed;
  final bool active;
  final double size, glyphSize, radius;

  /// Defaults to [size]: the hover bar's buttons are 24 × 22 (X§3.2.1).
  final double? height;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    return KeyTooltip(
      label: tooltip,
      keys: keys,
      child: Pressable(
        onPressed: onPressed,
        radius: radius,
        builder: (context, hover) => Container(
          width: size,
          height: height ?? size,
          decoration: BoxDecoration(
            color: hover ? c.ink(0.08) : null,
            borderRadius: BorderRadius.circular(radius),
          ),
          alignment: Alignment.center,
          child: GlyphIcon(
            glyph,
            size: glyphSize,
            color: active || hover ? c.fg : c.ink(c.t2),
            filled: active,
            cutout: c.bg,
          ),
        ),
      ),
    );
  }
}

/// A popover surface: the context menu, palette and tip (X§2.4, §2.5).
class Popover extends StatelessWidget {
  const Popover({
    super.key,
    required this.child,
    this.width,
    this.padding = const EdgeInsets.all(4),
  });
  final Widget child;
  final double? width;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    return Container(
      width: width,
      padding: padding,
      decoration: BoxDecoration(
        color: c.pop,
        borderRadius: BorderRadius.circular(8),
        boxShadow: [
          BoxShadow(color: c.ink(0.14), spreadRadius: 1),
          const BoxShadow(
            color: Color(0x80000000),
            offset: Offset(0, 12),
            blurRadius: 32,
          ),
        ],
      ),
      child: child,
    );
  }
}

enum DotState { ok, warn, hollow }

/// The 6 px state dot: green, warning, or hollow for "none" (X§3.4).
class StateDot extends StatelessWidget {
  const StateDot(this.state, {super.key, this.size = 6});
  final DotState state;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: switch (state) {
          DotState.ok => c.ok,
          DotState.warn => c.warn,
          DotState.hollow => null,
        },
        border: state == DotState.hollow
            ? Border.all(color: c.ink(c.t3))
            : null,
      ),
    );
  }
}
