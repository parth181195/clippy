import 'package:flutter/material.dart';

import '../../data/clip.dart';
import '../../ui/glyphs.dart';
import '../../ui/primitives.dart';
import '../../ui/tokens.dart';

/// What a card's hover bar (and the stage's, plan 2a Call 9) can do. A null
/// callback hides its button: Send until M5, Edit for clips it can't edit.
class ClipCardActions {
  const ClipCardActions(
      {this.onSend, this.sendLabel = 'Send to phone', required this.onFavourite, required this.onPin, this.onEdit, required this.onDelete});
  final VoidCallback? onSend;

  /// "Send to Pixel 8", with " · up to 10 MB" on images and files.
  final String sendLabel;
  final VoidCallback onFavourite;
  final VoidCallback onPin;
  final VoidCallback? onEdit;
  final VoidCallback onDelete;
}

/// The hover action bar (X§3.2.1): send, favourite, pin, edit (text, code
/// and link only) and delete, each with a tooltip naming its key (P03-26).
class HoverBar extends StatelessWidget {
  const HoverBar({super.key, required this.clip, required this.actions});
  final ClipSummary clip;
  final ClipCardActions actions;

  static const _editable = {ContentType.text, ContentType.code, ContentType.link};

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    Widget btn(Glyph g, String tip, String keys, VoidCallback onTap, {bool on = false}) => IconBtn(g,
        tooltip: tip, keys: keys, onPressed: onTap, active: on, size: 24, height: 22, radius: 3, glyphSize: 12);
    return Container(
      key: const ValueKey('hover-bar'),
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: c.pop,
        borderRadius: BorderRadius.circular(4),
        boxShadow: [BoxShadow(color: c.ink(c.hl), spreadRadius: 1)],
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (actions.onSend != null) btn(Glyph.phone, actions.sendLabel, 'Ctrl Shift S', actions.onSend!),
        btn(Glyph.star, clip.isFavorite ? 'Remove from favourites' : 'Favourite', 'Ctrl S', actions.onFavourite,
            on: clip.isFavorite),
        btn(Glyph.pin, clip.isPinned ? 'Unpin' : 'Pin to front', 'Ctrl Shift P', actions.onPin, on: clip.isPinned),
        if (actions.onEdit != null && _editable.contains(clip.type)) btn(Glyph.edit, 'Edit', 'Ctrl E', actions.onEdit!),
        btn(Glyph.trash, 'Delete', 'Del', actions.onDelete),
      ]),
    );
  }
}
