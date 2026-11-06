import 'package:flutter/material.dart';

import '../data/clip.dart';
import '../ui/primitives.dart';
import '../ui/tokens.dart';
import 'cards/stage.dart';
import 'panel_model.dart';

typedef FooterAction = ({String label, String keys});

/// The footer's actions for the selected clip when no stage shows (X§3.4):
/// Paste, the type's one secondary (the stage's), and Actions.
List<FooterAction> footerActionsFor(ContentType t) => [
      (label: 'Paste', keys: '↵'),
      if (stageSecondaryFor(t) case final s?) (label: s.label, keys: s.keys),
      (label: 'Actions', keys: 'Ctrl K'),
    ];

/// The footer (design extract §3.4): the sync caption on the left (M5), the
/// selected clip's actions on the right. While the stage shows, the stage
/// carries the actions and the footer reads "Actions Ctrl K · Shortcuts ?".
class Footer extends StatelessWidget {
  const Footer({super.key, required this.model, required this.stageShowing, this.caption, this.actionsOff = false});

  final PanelModel model;
  final bool stageShowing;

  /// The sync caption: M5.
  final Widget? caption;

  /// The editor carries its own buttons (X§3.9: sync caption only).
  final bool actionsOff;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    final sel = model.selected;
    final List<FooterAction> actions = actionsOff
        ? const []
        : stageShowing
        ? const [(label: 'Actions', keys: 'Ctrl K'), (label: 'Shortcuts', keys: '?')]
        : sel == null
            ? const []
            : footerActionsFor(sel.type);
    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: c.ink(c.hl)))),
      child: Row(children: [
        ?caption,
        const Spacer(),
        for (final (i, a) in actions.indexed) ...[
          if (i > 0) const SizedBox(width: 20),
          KeyHint(a.label, a.keys, primary: !stageShowing && i == 0),
        ],
      ]),
    );
  }
}
