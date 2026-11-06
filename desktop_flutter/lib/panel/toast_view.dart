import 'package:flutter/material.dart';

import '../ui/primitives.dart';
import '../ui/tokens.dart';
import 'panel_model.dart';

/// The toast at the bottom right (design extract §3.10, PX-25): a dot in its
/// tone, the text, and an optional action. The model times it (2.4 s).
class ToastView extends StatelessWidget {
  const ToastView({super.key, required this.toast});
  final Toast toast;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    final warn = toast.tone == ToastTone.warn;
    return Container(
      constraints: const BoxConstraints(maxWidth: 640),
      height: 36,
      padding: const EdgeInsets.only(left: 12, right: 6),
      decoration: BoxDecoration(color: c.pop, borderRadius: BorderRadius.circular(4), boxShadow: [
        BoxShadow(color: c.ink(0.14), spreadRadius: 1),
        const BoxShadow(color: Color(0x66000000), offset: Offset(0, 8), blurRadius: 24),
      ]),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        StateDot(warn ? DotState.warn : DotState.ok),
        const SizedBox(width: 10),
        Flexible(
          child: Text(toast.text,
              maxLines: 1, overflow: TextOverflow.ellipsis, style: ClippyText.sans(13, color: warn ? c.warnt : c.fg)),
        ),
        if (toast.action != null) ...[
          const SizedBox(width: 10),
          TextBtn(toast.action!, height: 26, onPressed: toast.onAction),
        ] else
          const SizedBox(width: 6),
      ]),
    );
  }
}
