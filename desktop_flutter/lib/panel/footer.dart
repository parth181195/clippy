import 'package:flutter/material.dart';

import '../data/clip.dart';
import '../ui/primitives.dart';
import '../ui/tokens.dart';
import 'cards/stage.dart';
import 'panel_model.dart';

typedef FooterAction = ({String label, String keys});

/// The footer's actions for the selected clip when no stage shows (X§3.4):
/// Paste, the type's one secondary (the stage's), and Actions.
List<FooterAction> footerActionsFor(ContentType t, {bool secret = false, bool revealed = false}) => [
      (label: 'Paste', keys: '↵'),
      if (secret)
        (label: revealed ? 'Hide' : 'Reveal', keys: 'Ctrl U')
      else if (stageSecondaryFor(t) case final s?)
        (label: s.label, keys: s.keys),
      (label: 'Actions', keys: 'Ctrl K'),
    ];

/// The footer (design extract §3.4): the sync caption on the left (M5), the
/// selected clip's actions on the right. While the stage shows, the stage
/// carries the actions and the footer reads "Actions Ctrl K · Shortcuts ?".
class Footer extends StatelessWidget {
  const Footer({super.key, required this.model, required this.stageShowing, this.caption, this.actionsOff = false,
      this.vertical = false, this.colourView = false});

  /// Colour detail's actions (X§3.8): Paste, Copy HEX 1, Actions.
  final bool colourView;

  /// The column's footer: 64 h, the caption over the actions (X§3.12).
  final bool vertical;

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
        : colourView
        ? const [(label: 'Paste', keys: '↵'), (label: 'Copy HEX', keys: '1'), (label: 'Actions', keys: 'Ctrl K')]
        : stageShowing
        ? const [(label: 'Actions', keys: 'Ctrl K'), (label: 'Shortcuts', keys: '?')]
        : sel == null
            ? const []
            : footerActionsFor(sel.type, secret: model.isSecret(sel), revealed: model.isRevealed(sel.id));
    final hints = [
      for (final (i, a) in actions.indexed) ...[
        if (i > 0) SizedBox(width: vertical ? 18 : 20),
        KeyHint(a.label, a.keys, primary: (!stageShowing || colourView) && i == 0),
      ],
    ];
    if (vertical) {
      return Container(
        key: const ValueKey('footer'),
        height: 64,
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(border: Border(top: BorderSide(color: c.ink(c.hl)))),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (caption != null) ...[caption!, const SizedBox(height: 8)],
          // Scales down rather than overflow a narrow column.
          FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Row(children: hints)),
        ]),
      );
    }
    return Container(
      key: const ValueKey('footer'),
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: c.ink(c.hl)))),
      child: Row(children: [
        ?caption,
        const Spacer(),
        ...hints,
      ]),
    );
  }
}
