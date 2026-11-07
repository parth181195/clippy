import 'dart:async';

import 'package:flutter/material.dart';

import '../app/incognito.dart';
import '../ui/primitives.dart';
import '../ui/tokens.dart';

/// The incognito banner under the header (X§3.6, S7): the warning dot,
/// "Incognito", what it means, the auto-off countdown, and Resume capture.
class IncognitoBanner extends StatefulWidget {
  const IncognitoBanner({super.key, required this.incognito, this.vertical = false});
  final Incognito incognito;

  /// Docked: the status and countdown on one line, the message and Resume on
  /// the next, so the message isn't squeezed out (plan 8 Call 5).
  final bool vertical;

  @override
  State<IncognitoBanner> createState() => _IncognitoBannerState();
}

class _IncognitoBannerState extends State<IncognitoBanner> {
  late final Timer _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    final left = widget.incognito.remaining;
    final resume = Pressable(
      onPressed: widget.incognito.resume,
      builder: (context, hover) => Container(
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        alignment: Alignment.center,
        decoration: BoxDecoration(color: c.ink(hover ? 0.12 : 0.08), borderRadius: BorderRadius.circular(4)),
        child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic, children: [
          Text('Resume capture', style: ClippyText.sans(13, color: c.fg)),
          const SizedBox(width: 6),
          Text('Ctrl Shift I', style: ClippyText.sans(12, color: c.ink(c.t3))),
        ]),
      ),
    );
    const message = 'Clippy isn’t saving or syncing new copies.';
    if (widget.vertical) {
      return Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.ink(c.hl)))),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            const StateDot(DotState.warn),
            const SizedBox(width: 10),
            Text('Incognito', style: ClippyText.sans(13, weight: FontWeight.w500, color: c.warnt)),
            const Spacer(),
            if (left != null)
              Text('Resumes in ${countdown(left)}', style: ClippyText.sans(13, tabular: true, color: c.ink(c.t3))),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: Text(message, maxLines: 2, style: ClippyText.sans(13, color: c.ink(c.t2)))),
            const SizedBox(width: 12),
            resume,
          ]),
        ]),
      );
    }
    return Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.ink(c.hl)))),
      child: Row(children: [
        const StateDot(DotState.warn),
        const SizedBox(width: 10),
        Text('Incognito', style: ClippyText.sans(13, weight: FontWeight.w500, color: c.warnt)),
        const SizedBox(width: 10),
        // The message and the countdown take what's left; the button ends the row.
        Expanded(
          child: Row(children: [
            Flexible(
              child: Text(message,
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: ClippyText.sans(13, color: c.ink(c.t2))),
            ),
            if (left != null) ...[
              const SizedBox(width: 10),
              Text('Resumes in ${countdown(left)}', style: ClippyText.sans(13, tabular: true, color: c.ink(c.t3))),
            ],
          ]),
        ),
        const SizedBox(width: 12),
        resume,
      ]),
    );
  }
}

/// The footer's caption while capture is paused (X §3.4 states): the warn
/// dot and "Capture paused". The phone part arrives with M5.
class PausedCaption extends StatelessWidget {
  const PausedCaption({super.key});

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      const StateDot(DotState.warn),
      const SizedBox(width: 8),
      Text('Capture paused', style: ClippyText.sans(12, color: c.warnt)),
    ]);
  }
}
