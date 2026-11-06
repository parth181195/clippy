import 'package:flutter/material.dart';

import '../data/clip.dart';
import '../ui/primitives.dart';
import '../ui/tokens.dart';
import 'header.dart';
import 'menu_parts.dart';
import 'panel_model.dart';

/// Ctrl+P's type menu (P02-05 changed on purpose): the seven types with
/// their whole-history counts; choosing one sets the search token.
class TypeMenuView extends StatefulWidget {
  const TypeMenuView({super.key, required this.model});
  final PanelModel model;

  @override
  State<TypeMenuView> createState() => TypeMenuState();
}

class TypeMenuState extends State<TypeMenuView> implements MenuNav {
  int index = 0;

  static const types = ContentType.values;

  @override
  void move(int delta) => setState(() => index = (index + delta) % types.length);

  @override
  void choose([int? i]) {
    widget.model.setType(types[i ?? index]);
    widget.model.closeOverlay();
  }

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    final counts = widget.model.counts.byType;
    return Popover(
      width: 240,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        for (final (i, t) in types.indexed)
          Pressable(
            onPressed: () => choose(i),
            builder: (context, hover) => Container(
              height: 28,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: i == index || hover ? c.ink(c.sf) : null,
                borderRadius: BorderRadius.circular(4),
                border: i == index ? Border.all(color: c.sel) : null,
              ),
              child: Row(children: [
                Expanded(child: Text(typeName(t), style: ClippyText.sans(13, color: i == index ? c.fg : c.ink(c.t2)))),
                Text('${counts[t] ?? 0}', style: ClippyText.sans(12, tabular: true, color: c.ink(c.t3))),
              ]),
            ),
          ),
      ]),
    );
  }
}
