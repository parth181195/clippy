import 'package:flutter/material.dart';

import '../data/clippy_db.dart';
import '../paste/paste_service.dart';
import 'footer.dart';
import 'edit_view.dart';
import 'header.dart';
import 'keymap.dart';
import 'panel_callbacks.dart';
import 'panel_model.dart';
import 'strip.dart';
import 'type_menu.dart';

export 'footer.dart' show footerActionsFor;
export 'panel_callbacks.dart';

/// The panel (design extract §3): header 56, body 288, footer 36. It reads
/// [model], which outlives it (the tree is unmounted on every hide).
class PanelView extends StatefulWidget {
  const PanelView({
    super.key,
    required this.model,
    required this.db,
    required this.on,
    required this.controller,
    required this.panelChord,
  });

  final PanelModel model;
  final ClippyDb db;
  final PanelCallbacks on;
  final ScrollController controller;

  /// The open-panel shortcut as the user bound it, for the first-run text.
  final String panelChord;

  @override
  State<PanelView> createState() => PanelViewState();
}

class PanelViewState extends State<PanelView> {
  late final TextEditingController search = TextEditingController(text: widget.model.query);
  final searchFocus = FocusNode(debugLabel: 'search');
  final typeMenuKey = GlobalKey<TypeMenuState>();

  PanelModel get m => widget.model;

  @override
  void initState() {
    super.initState();
    m.addListener(_syncSearch);
  }

  @override
  void dispose() {
    m.removeListener(_syncSearch);
    search.dispose();
    searchFocus.dispose();
    super.dispose();
  }

  late PanelScreen _screen = widget.model.view;

  /// The model can clear the query (Esc); the field follows, caret at the end.
  /// Leaving the editor gives the search field its focus back.
  void _syncSearch() {
    if (m.view != _screen) {
      _screen = m.view;
      if (_screen == PanelScreen.list) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) searchFocus.requestFocus();
        });
      }
    }
    if (search.text != m.query) {
      search.value = TextEditingValue(text: m.query, selection: TextSelection.collapsed(offset: m.query.length));
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) => ListenableBuilder(
          listenable: m,
          builder: (context, _) {
            final editing = m.view == PanelScreen.edit;
            final stageShowing = !editing && !m.multi && m.selected != null;
            return PanelKeys(model: m, on: widget.on, typeMenu: typeMenuKey, enabled: !editing, child: Stack(children: [
              Column(children: [
                Header(model: m, on: widget.on, search: search, focus: searchFocus, readOnly: editing),
                Expanded(
                  child: editing
                      ? EditView(
                          key: ValueKey(m.editingId),
                          model: m,
                          db: widget.db,
                          pasteNew: (id) => widget.on.paste(id, PasteMode.normal),
                        )
                      : Strip(model: m, db: widget.db, controller: widget.controller, on: widget.on,
                          panelWidth: box.maxWidth),
                ),
                Footer(model: m, stageShowing: stageShowing, actionsOff: editing),
              ]),
              if (m.overlay is TypeMenu)
                Positioned(left: 44, top: 52, child: TypeMenuView(key: typeMenuKey, model: m)),
            ]));
          },
        ),
      );
}
