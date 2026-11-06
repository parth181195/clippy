import 'package:flutter/services.dart';

import '../../data/clip.dart';
import '../cards/clip_card.dart';
import '../panel_callbacks.dart';
import '../panel_model.dart';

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
  final send = on.send;
  return ClipCardActions(
    onSend: send == null ? null : () => send(c.id),
    onFavourite: () => m.toggleFavourite(c.id),
    onPin: () => m.togglePin(c.id),
    onEdit: () => m.startEdit(c.id),
    onDelete: () => m.delete(c.id),
  );
}
