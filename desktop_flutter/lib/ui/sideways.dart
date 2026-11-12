import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// The vertical wheel scrolls a horizontal strip sideways, at 2× (P03-31).
/// Flutter leaves a vertical wheel alone over a horizontal Scrollable.
void scrollSideways(ScrollController c, PointerSignalEvent e) {
  if (e is! PointerScrollEvent || e.scrollDelta.dy == 0 || e.scrollDelta.dx != 0 || !c.hasClients) return;
  GestureBinding.instance.pointerSignalResolver.register(e, (event) {
    final p = c.position;
    final dy = (event as PointerScrollEvent).scrollDelta.dy;
    c.jumpTo((p.pixels + dy * 2).clamp(0, p.maxScrollExtent));
  });
}

/// A horizontal [SingleChildScrollView] that the vertical wheel moves too, as
/// the clips strip does: the strip forms of pairing, adding a code and colour
/// detail.
class SidewaysScrollView extends StatefulWidget {
  const SidewaysScrollView({super.key, required this.child, this.padding});
  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  State<SidewaysScrollView> createState() => _SidewaysScrollViewState();
}

class _SidewaysScrollViewState extends State<SidewaysScrollView> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
        onPointerSignal: (e) => scrollSideways(_scroll, e),
        child: SingleChildScrollView(
          controller: _scroll,
          scrollDirection: Axis.horizontal,
          padding: widget.padding,
          child: widget.child,
        ),
      );
}
