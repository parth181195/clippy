import 'package:flutter/material.dart';

import '../ui/primitives.dart';
import '../ui/tokens.dart';
import 'panel_model.dart';

/// The three first-run tips (S13; tips 2 and 3 are plan 2a Call 10).
const onboardingTips = [
  ('Just start typing', 'The search box already has focus. Use the arrow keys to move, Enter to paste and Esc to close.'),
  ('Keep what matters', 'Ctrl S keeps a clip in Favourites. Ctrl Shift P pins it to the front.'),
  ('Everything else is in Ctrl K', "Every action for the selected clip, and Clippy's own, is one search away."),
];

/// A tip under the header (design extract §3.11). It never takes focus:
/// typing still searches.
class OnboardingTip extends StatelessWidget {
  const OnboardingTip({super.key, required this.model, required this.step, this.width = 380});
  final PanelModel model;
  final int step;

  /// 380 in the strip; null fills the column (plan 8 Call 5).
  final double? width;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    final (title, body) = onboardingTips[step.clamp(0, 2)];
    return Popover(
      width: width,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: ClippyText.sans(14, weight: FontWeight.w600, color: c.fg)),
        const SizedBox(height: 6),
        Text(body, style: ClippyText.sans(13, height: 20, color: c.ink(c.t2))),
        const SizedBox(height: 6),
        Row(children: [
          Text('Tip ${step + 1} of 3', style: ClippyText.sans(12, tabular: true, color: c.ink(c.t3))),
          const Spacer(),
          TextBtn('Skip tips', height: 26, onPressed: model.skipTips),
          const SizedBox(width: 4),
          PrimaryBtn(step < 2 ? 'Next' : 'Done', height: 26, onPressed: model.nextTip),
        ]),
      ]),
    );
  }
}
