import 'package:flutter/material.dart';

import '../actions/run_action.dart';
import '../capture/secret.dart';
import '../data/clip.dart';
import '../data/clippy_db.dart';
import '../ui/primitives.dart';
import 'menu_parts.dart';
import 'panel_callbacks.dart';
import 'panel_model.dart';
import 'send_to_phone.dart';

/// One thing a clip menu (right-click or Ctrl+K) can do.
class ClipMenuItem {
  const ClipMenuItem(this.label, this.run, {this.keys = '', this.note, this.enabled = true});
  final String label;
  final String keys;
  final String? note;
  final bool enabled;
  final VoidCallback run;
}

/// Runs a custom action: success hides the panel, failure says why (PX-15), and
/// a clip starting with "-" asks first (plan 8 Call 3).
Future<void> runClipAction(PanelModel m, PanelCallbacks on, int clipId, ClipAction a) async {
  switch (await on.runAction!(clipId, a)) {
    case ActionOk():
      on.hide();
    case ActionFailed(:final message):
      m.showToast('Action failed: $message', tone: ToastTone.warn);
    case ActionAsk(:final message):
      m.showToast(message, tone: ToastTone.warn);
  }
}

/// The type's custom actions (PX-15): the default one shows Ctrl O, the
/// owner's own say so. Emoji has none (PX-16).
List<ClipMenuItem> typeActionItems(PanelModel m, PanelCallbacks on, ClippyDb db, ClipSummary c) => [
      if (on.runAction != null && c.type != ContentType.emoji)
        for (final a in db.actionsFor(c.type))
          ClipMenuItem(a.label, () => runClipAction(m, on, c.id, a),
              keys: a.isDefault && c.type == ContentType.link ? 'Ctrl O' : ''),
    ];

/// Favourite, pin, edit and delete, as the menu and the palette list them.
List<ClipMenuItem> clipStateItems(PanelModel m, ClipSummary c, {String edit = 'Edit'}) => [
      ClipMenuItem(c.isFavorite ? 'Remove from favourites' : 'Favourite', () => m.toggleFavourite(c.id), keys: 'Ctrl S'),
      ClipMenuItem(c.isPinned ? 'Unpin' : 'Pin to front', () => m.togglePin(c.id), keys: 'Ctrl Shift P'),
      ClipMenuItem(edit, () => m.startEdit(c.id), keys: 'Ctrl E'),
    ];

/// The right-click menu (P03-27, design extract §3.5 S2): the type's actions,
/// then Send (M5), Favourite, Pin to front and Edit, then Delete.
class ContextMenuView extends StatefulWidget {
  const ContextMenuView({super.key, required this.model, required this.db, required this.clipId, required this.on});

  final PanelModel model;
  final ClippyDb db;
  final int clipId;
  final PanelCallbacks on;

  @override
  State<ContextMenuView> createState() => ContextMenuState();
}

class ContextMenuState extends State<ContextMenuView> implements MenuNav {
  int _index = 0;

  List<List<ClipMenuItem>> get _groups {
    final m = widget.model;
    final c = widget.db.summaryOf(widget.clipId);
    if (c == null) return const [];
    final on = widget.on;
    final phones = on.phones?.call() ?? const [];
    final canSend = on.send != null && !isMaskedClip(c);
    return [
      typeActionItems(m, widget.on, widget.db, c),
      [
        if (canSend && phones.length < 2)
          ClipMenuItem(sendLabel(on, c), () => sendToPhone(m, on, c.id), keys: 'Ctrl Shift S'),
        // Several phones (P11-14): each, with what happens.
        if (canSend && phones.length >= 2)
          for (final p in phones)
            ClipMenuItem('Send to ${p.name}', () => sendToPhone(m, on, c.id, deviceId: p.deviceId),
                note: p.connected ? 'connected' : 'offline · queue'),
        ...clipStateItems(m, c),
      ],
      [ClipMenuItem('Delete', () => m.delete(c.id), keys: 'Del')],
    ].where((g) => g.isNotEmpty).toList();
  }

  List<ClipMenuItem> get _items => [for (final g in _groups) ...g];

  @override
  void move(int delta) {
    final n = _items.length;
    if (n > 0) setState(() => _index = (_index + delta) % n);
  }

  @override
  void choose() {
    final items = _items;
    if (items.isEmpty) return widget.model.closeOverlay(); // its clip is gone
    _run(items[_index.clamp(0, items.length - 1)]);
  }

  void _run(ClipMenuItem item) {
    widget.model.closeOverlay();
    item.run();
  }

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    var i = 0;
    for (final (g, items) in _groups.indexed) {
      if (g > 0) rows.add(const MenuSeparator());
      for (final item in items) {
        final here = i++;
        rows.add(MenuRow(label: item.label, keys: item.keys, note: item.note, enabled: item.enabled,
            selected: here == _index, onTap: () => _run(item)));
      }
    }
    return Popover(width: 240, child: Column(mainAxisSize: MainAxisSize.min, children: rows));
  }
}
