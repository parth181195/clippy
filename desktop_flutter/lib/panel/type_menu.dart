import 'package:flutter/material.dart';

import '../data/clip.dart';
import '../ui/primitives.dart';
import '../ui/tokens.dart';
import 'header.dart';
import 'menu_parts.dart';
import 'panel_model.dart';

/// Ctrl+P's type menu (P02-05 changed on purpose): the seven types with
/// their whole-history counts, and beside them the When group (plan 8 Call 4).
/// Choosing a type sets the type token; choosing a date, the date token. The
/// arrows run through the types, then on into When.
class TypeMenuView extends StatefulWidget {
  const TypeMenuView({super.key, required this.model});
  final PanelModel model;

  /// Two 184 columns, a hairline between, 4 of padding each side.
  static const width = 4 + 184 + 9 + 184 + 4.0;

  @override
  State<TypeMenuView> createState() => TypeMenuState();
}

class TypeMenuState extends State<TypeMenuView> implements MenuNav {
  int index = 0;

  static const types = ContentType.values;
  static const dates = DateToken.values;
  static final _count = types.length + dates.length;

  late final Map<DateToken, int> _dateCounts = {
    for (final d in dates) d: widget.model.db.countClips(ClipQuery(date: d, now: widget.model.now())),
  };

  @override
  void move(int delta) => setState(() => index = (index + delta) % _count);

  @override
  void choose([int? i]) {
    final n = i ?? index;
    if (n < types.length) {
      widget.model.setType(types[n]);
    } else {
      widget.model.setDate(dates[n - types.length]);
    }
    widget.model.closeOverlay();
  }

  Widget _row(ClippyColors c, int i, String label, int count) => Pressable(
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
            Expanded(child: Text(label, style: ClippyText.sans(13, color: i == index ? c.fg : c.ink(c.t2)))),
            Text('$count', style: ClippyText.sans(12, tabular: true, color: c.ink(c.t3))),
          ]),
        ),
      );

  // X§3.5's group head: 26 h, bottom-aligned, 12 px --t3.
  Widget _head(ClippyColors c, String text) => Container(
        height: 26,
        alignment: Alignment.bottomLeft,
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 4),
        child: Text(text, style: ClippyText.sans(12, color: c.ink(c.t3))),
      );

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    final counts = widget.model.counts.byType;
    return Popover(
      width: TypeMenuView.width,
      child: IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            width: 184,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              _head(c, 'Type'),
              for (final (i, t) in types.indexed) _row(c, i, typeName(t), counts[t] ?? 0),
            ]),
          ),
          Container(width: 1, margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 6), color: c.ink(c.hl)),
          SizedBox(
            width: 184,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              _head(c, 'When'),
              for (final (i, d) in dates.indexed) _row(c, types.length + i, d.label, _dateCounts[d] ?? 0),
            ]),
          ),
        ]),
      ),
    );
  }
}
