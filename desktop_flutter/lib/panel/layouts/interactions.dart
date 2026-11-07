import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';

import '../../data/clip.dart';
import '../../paste/paste_service.dart';
import '../cards/clip_card.dart';
import '../cards/stage.dart';
import '../panel_callbacks.dart';
import '../panel_model.dart';
import '../send_to_phone.dart';

/// A click on a clip, in any layout (P04-09): Ctrl toggles it in the
/// multi-selection, Shift adds the range, a plain click selects it.
void clickClip(PanelModel m, int id) {
  final keys = HardwareKeyboard.instance;
  if (keys.isControlPressed) {
    m.toggleChosen(id);
  } else if (keys.isShiftPressed) {
    m.chooseRangeTo(id);
  } else {
    if (m.multi) m.clearChosen();
    m.select(id);
  }
}

/// A right-click: the clip is selected (outside a multi-selection) and its
/// menu opens there (P03-27; plan 2a C2).
void openClipMenu(PanelModel m, int id, Offset at) {
  if (!m.multi) m.select(id);
  m.openOverlay(ContextMenu(clipId: id, at: at));
}

/// The hover bar's actions for [c] (P03-26).
ClipCardActions cardActions(PanelModel m, PanelCallbacks on, ClipSummary c) {
  // A secret never syncs, revealed or not.
  final send = m.isSecret(c) ? null : on.send;
  return ClipCardActions(
    onSend: send == null ? null : () => sendToPhone(m, on, c.id),
    sendLabel: sendLabel(on, c),
    onFavourite: () => m.toggleFavourite(c.id),
    onPin: () => m.togglePin(c.id),
    onEdit: () => m.startEdit(c.id),
    onDelete: () => m.delete(c.id),
  );
}

/// Paste, the type's one secondary and Send, for the stage and Spotlight's
/// info block (X§3.2.2, §3.3).
StageActions stageActions(PanelModel m, PanelCallbacks on, ClipSummary c) {
  if (m.isSecret(c)) {
    return StageActions(
      onPaste: () => on.paste(c.id, PasteMode.normal),
      secondary: (label: m.isRevealed(c.id) ? 'Hide' : 'Reveal', keys: 'Ctrl U', run: () => m.toggleReveal(c.id)),
    );
  }
  final s = stageSecondaryFor(c.type);
  final VoidCallback? run = switch (s?.kind) {
    StageSecondaryKind.edit => () => m.startEdit(c.id),
    StageSecondaryKind.open when on.open != null => () => on.open!(c.id),
    StageSecondaryKind.copyOnly when on.copyOnly != null => () => on.copyOnly!(c.id),
    StageSecondaryKind.detail => () => m.openColour(c.id),
    _ => null,
  };
  return StageActions(
    onPaste: () => on.paste(c.id, PasteMode.normal),
    secondary: s == null || run == null ? null : (label: s.label, keys: s.keys, run: run),
    send: on.send == null ? null : (label: sendLabel(on), run: () => sendToPhone(m, on, c.id)),
  );
}

/// Scrolls a list of [extent]-high rows the least that shows row [index].
void revealRow(ScrollController sc, int index, double extent) {
  if (!sc.hasClients) return;
  final p = sc.position;
  final top = index * extent, bottom = top + extent;
  var to = p.pixels;
  if (top < to) {
    to = top;
  } else if (bottom > to + p.viewportDimension) {
    to = bottom - p.viewportDimension;
  }
  if (to != p.pixels) sc.jumpTo(to.clamp(0, p.maxScrollExtent));
}
