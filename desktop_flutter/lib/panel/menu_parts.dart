import 'package:flutter/material.dart';

import '../ui/primitives.dart';
import '../ui/tokens.dart';

/// A list overlay the panel's keys can drive while the search field keeps
/// focus: the type menu and the context menu.
abstract interface class MenuNav {
  void move(int delta);
  void choose();
}

/// One menu or palette row (X§3.5): 28 h, 13 px, the label, a note, the key.
class MenuRow extends StatelessWidget {
  const MenuRow({
    super.key,
    required this.label,
    this.keys = '',
    this.note,
    this.enabled = true,
    this.selected = false,
    this.outlined = false,
    required this.onTap,
  });

  /// Palette and format rows outline the selection; menu rows only shade it
  /// (X§2.5, §3.5).
  final bool outlined;

  final String label;
  final String keys;
  final String? note;
  final bool enabled;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    return Pressable(
      onPressed: enabled ? onTap : null,
      builder: (context, hover) => Container(
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: selected || hover ? c.ink(c.sf) : null,
          borderRadius: BorderRadius.circular(4),
          border: selected && outlined ? Border.all(color: c.sel) : null,
        ),
        child: Opacity(
          opacity: enabled ? 1 : 0.5,
          child: Row(children: [
            Expanded(
              child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: ClippyText.sans(13, color: selected ? c.fg : c.ink(c.t2))),
            ),
            if (note != null) ...[
              const SizedBox(width: 10),
              Text(note!, style: ClippyText.sans(12, color: c.ink(c.t3))),
            ],
            if (keys.isNotEmpty) ...[
              const SizedBox(width: 10),
              Text(keys, style: ClippyText.sans(12, color: c.ink(c.t3))),
            ],
          ]),
        ),
      ),
    );
  }
}

class MenuSeparator extends StatelessWidget {
  const MenuSeparator({super.key});

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    return Container(
        key: const ValueKey('menu-separator'), height: 1, margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        color: c.ink(c.hl));
  }
}

/// A palette group's head: 26 h, bottom-aligned, 12 px meta (X§3.5 S3).
class MenuGroupHead extends StatelessWidget {
  const MenuGroupHead(this.label, {super.key});
  final String label;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    return Container(
      height: 26,
      alignment: Alignment.bottomLeft,
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 4),
      child: Text(label, style: ClippyText.sans(12, color: c.ink(c.t3))),
    );
  }
}

/// Places a popover at [at], kept inside the panel.
class AnchoredLayout extends SingleChildLayoutDelegate {
  AnchoredLayout(this.at);
  final Offset at;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size childSize) => Offset(
        at.dx.clamp(8, (size.width - childSize.width - 8).clamp(8, double.infinity)).toDouble(),
        at.dy.clamp(8, (size.height - childSize.height - 8).clamp(8, double.infinity)).toDouble(),
      );

  @override
  bool shouldRelayout(AnchoredLayout old) => old.at != at;
}
