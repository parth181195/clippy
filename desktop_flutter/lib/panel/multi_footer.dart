import 'package:flutter/material.dart';

import '../paste/paste_service.dart';
import '../ui/primitives.dart';
import '../ui/tokens.dart';
import 'panel_callbacks.dart';
import 'panel_model.dart';
import 'send_to_phone.dart';

/// The footer while clips are multi-selected (design extract §3.4, S6):
/// the count, then merge, send (M5), delete and clear, then the one primary,
/// "Paste all in order". Docked, the count and the primary share the first
/// line and the other actions wrap under it (plan 8 Call 5).
class MultiFooter extends StatelessWidget {
  const MultiFooter({super.key, required this.model, required this.on, this.vertical = false});
  final PanelModel model;
  final PanelCallbacks on;
  final bool vertical;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    final n = model.chosen.length;
    Widget action(String label, String keys, VoidCallback onTap, {String? note}) => Pressable(
          onPressed: onTap,
          builder: (context, hover) => Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic, children: [
            Text(label, style: ClippyText.sans(12, color: hover ? c.fg : c.ink(c.t2))),
            const SizedBox(width: 6),
            Text(note == null ? keys : '$keys $note', style: ClippyText.sans(12, color: c.ink(c.t3))),
          ]),
        );
    void pasteAll() {
      if (model.takePasteAll() case final text?) on.pasteText?.call(text, PasteMode.normal);
    }

    if (vertical) {
      return Container(
        key: const ValueKey('footer'),
        padding: const EdgeInsets.fromLTRB(16, 10, 12, 12),
        decoration: BoxDecoration(color: c.ink(0.04), border: Border(top: BorderSide(color: c.ink(c.hl)))),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Text('$n selected', style: ClippyText.sans(13, weight: FontWeight.w500, tabular: true, color: c.fg)),
            const SizedBox(width: 10),
            Expanded(
              child: Text('Pasted in the order shown',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: ClippyText.sans(12, color: c.ink(c.t3))),
            ),
            PrimaryBtn('Paste all in order', keys: '↵', height: 26, onPressed: pasteAll),
          ]),
          const SizedBox(height: 8),
          Wrap(spacing: 16, runSpacing: 6, children: [
            if (on.send != null) action('Send to phone', 'Ctrl Shift S', () => sendChosen(model, on)),
            action('Merge', 'Ctrl M', model.mergeChosen),
            action('Delete', 'Del', model.deleteChosen, note: '· keeps pinned and favourites'),
            action('Clear', 'Esc', model.clearChosen),
          ]),
        ]),
      );
    }
    return Container(
      height: 36,
      padding: const EdgeInsets.only(left: 16, right: 6),
      decoration: BoxDecoration(color: c.ink(0.04), border: Border(top: BorderSide(color: c.ink(c.hl)))),
      child: Row(children: [
        Text('$n selected', style: ClippyText.sans(13, weight: FontWeight.w500, tabular: true, color: c.fg)),
        const SizedBox(width: 16),
        Flexible(
          child: Text('Pasted in the order shown',
              maxLines: 1, overflow: TextOverflow.ellipsis, style: ClippyText.sans(12, color: c.ink(c.t3))),
        ),
        const Spacer(),
        if (on.send != null) ...[
          action('Send to phone', 'Ctrl Shift S', () => sendChosen(model, on)),
          const SizedBox(width: 16),
        ],
        action('Merge into a new clip', 'Ctrl M', model.mergeChosen),
        const SizedBox(width: 16),
        action('Delete', 'Del', model.deleteChosen, note: '· keeps pinned and favourites'),
        const SizedBox(width: 16),
        action('Clear', 'Esc', model.clearChosen),
        const SizedBox(width: 16),
        PrimaryBtn('Paste all in order', keys: '↵', height: 26, onPressed: pasteAll),
      ]),
    );
  }
}
