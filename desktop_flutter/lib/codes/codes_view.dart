import 'dart:async';

import 'package:flutter/material.dart';

import '../panel/panel_model.dart';
import '../ui/primitives.dart';
import '../ui/sideways.dart';
import '../ui/tokens.dart';
import 'code_card.dart';
import 'codes_controller.dart';
import 'codes_service.dart';

/// The Codes segment (P09-01–P09-18): a note bar, then a row of code cards
/// refreshed every second, or the empty state.
class CodesView extends StatefulWidget {
  const CodesView({super.key, required this.controller, this.vertical = false});
  final CodesController controller;

  /// Docked: full-width rows down the column (plan 8 Call 5).
  final bool vertical;

  @override
  State<CodesView> createState() => _CodesViewState();
}

class _CodesViewState extends State<CodesView> {
  Timer? _tick;
  final _scroll = ScrollController();

  /// The code last scrolled into view. The strip rebuilds every second, and
  /// one code is always selected, so revealing on every build pulled the
  /// strip back from wherever the wheel had taken it; like the clips strip,
  /// it moves only when the selection does.
  int? _revealed;

  CodesController get k => widget.controller;

  @override
  void initState() {
    super.initState();
    // Ticks on the second, so a code turns over with the clock, not up to
    // a second late (final review, M4).
    final ms = k.nowMs() % 1000;
    _tick = Timer(Duration(milliseconds: 1000 - ms), () {
      if (!mounted) return;
      setState(() {});
      _tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
    });
    // Codes opened without a key: ask the keyring again, with its dialog.
    if (!k.codes.storage.available) unawaited(k.codes.retryKeyring());
  }

  @override
  void dispose() {
    _tick?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  void _reveal(List<CodeEntry> v, int? id) {
    final i = v.indexWhere((e) => e.id == id);
    if (i < 0 || !_scroll.hasClients) return;
    _revealed = id;
    final p = _scroll.position;
    final extent = widget.vertical ? codeRowHeight : codeCardWidth;
    final left = i * (extent + 12), right = left + extent + 32;
    var to = p.pixels;
    if (left < to) {
      to = left;
    } else if (right > to + p.viewportDimension) {
      to = right - p.viewportDimension;
    }
    if (to != p.pixels) _scroll.jumpTo(to.clamp(0, p.maxScrollExtent));
  }

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    return ListenableBuilder(
      listenable: k,
      builder: (context, _) {
        final visible = k.visible;
        final sel = k.selected?.id;
        if (sel != _revealed) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _reveal(visible, sel);
          });
        }
        final nows = {for (final n in k.codes.now(k.nowMs())) n.id: n};
        final sharing = [
          const StateDot(DotState.warn),
          const SizedBox(width: 8),
          Text('Masked: screen sharing', style: ClippyText.sans(12, color: c.warnt)),
          const SizedBox(width: 12),
        ];
        final about = Text('Generated on this computer · never saved to history or sent to your phone',
            maxLines: widget.vertical ? 2 : 1,
            overflow: TextOverflow.ellipsis,
            style: ClippyText.sans(12, color: c.ink(c.t3)));
        final buttons = [
          if (k.total > 0)
            TextBtn('Manage', keys: 'Ctrl Shift E', height: 24,
                onPressed: () => k.model.openCodesScreen(PanelScreen.codesManage)),
          if (k.codes.storage.available)
            TextBtn('Import', keys: 'Ctrl Shift O', height: 24,
                onPressed: () => k.model.openCodesScreen(PanelScreen.codesImport)),
        ];
        final border = BoxDecoration(border: Border(bottom: BorderSide(color: c.ink(c.hl))));
        // Docked, the note takes its own lines and the buttons go under it.
        final note = widget.vertical
            ? Container(
                padding: const EdgeInsets.fromLTRB(16, 8, 10, 6),
                decoration: border,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  about,
                  const SizedBox(height: 4),
                  Row(children: [if (k.sharing) ...sharing, const Spacer(), ...buttons]),
                ]),
              )
            : Container(
                height: 32,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: border,
                child: Row(children: [if (k.sharing) ...sharing, Expanded(child: about), ...buttons]),
              );
        if (k.total == 0) {
          return Column(children: [note, Expanded(child: _empty(c))]);
        }
        return Column(children: [
          note,
          Expanded(
            child: visible.isEmpty
                ? Center(
                    child: Text('No codes match “${k.model.query}”', style: ClippyText.sans(14, color: c.ink(c.t2))))
                : Listener(
                    onPointerSignal: widget.vertical ? null : (e) => scrollSideways(_scroll, e),
                    child: ListView.separated(
                      controller: _scroll,
                      scrollDirection: widget.vertical ? Axis.vertical : Axis.horizontal,
                      padding: widget.vertical
                          ? const EdgeInsets.fromLTRB(12, 10, 12, 10)
                          : const EdgeInsets.fromLTRB(16, 12, 16, 12),
                      itemCount: visible.length,
                      separatorBuilder: (_, _) =>
                          widget.vertical ? const SizedBox(height: 12) : const SizedBox(width: 12),
                      itemBuilder: (context, i) {
                        final e = visible[i];
                        return Align(
                          alignment: Alignment.topLeft,
                          child: CodeCard(
                            entry: e,
                            now: nows[e.id],
                            selected: e.id == sel,
                            masked: k.masking,
                            brokenText: k.codes.storage.available
                                ? 'Needs re-import'
                                : (k.codes.storage.locked ? 'Keyring locked' : 'No keyring'),
                            status: k.statusOf(e.id),
                            onTap: () => k.select(e.id),
                            onNext: e.id == sel ? k.hotpNext : null,
                            wide: widget.vertical,
                          ),
                        );
                      },
                    ),
                  ),
          ),
        ]);
      },
    );
  }

  Widget _empty(ClippyColors c) {
    final keyring = k.codes.storage.available;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(keyring ? 'No two-factor codes yet' : k.codes.keyringProblem,
              style: ClippyText.sans(18, weight: FontWeight.w600, color: c.fg)),
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Text(
              keyring
                  ? 'Import them from Ente Auth, or add one with its secret or an otpauth:// link.'
                  : k.codes.storage.locked
                      ? 'Clippy keeps two-factor secrets encrypted with your keyring, which is locked or waiting for your OK.'
                      : 'Clippy keeps two-factor secrets encrypted with your GNOME keyring, and none is running.',
              textAlign: TextAlign.center,
              style: ClippyText.sans(14, height: 21, color: c.ink(c.t2)),
            ),
          ),
          if (keyring) ...[
            const SizedBox(height: 12),
            Row(mainAxisSize: MainAxisSize.min, children: [
              PrimaryBtn('Import from Ente Auth', keys: 'Ctrl Shift O',
                  onPressed: () => k.model.openCodesScreen(PanelScreen.codesImport)),
              const SizedBox(width: 6),
              TextBtn('Add manually', keys: 'Ctrl Shift A', onPressed: () => k.model.openCodesScreen(PanelScreen.codesAdd)),
            ]),
          ],
        ]),
      ),
    );
  }
}

/// The footer while Codes is open: "x of y codes", the auto-clear
/// countdown, and the keys.
class CodesFooter extends StatefulWidget {
  const CodesFooter({super.key, required this.controller});
  final CodesController controller;

  @override
  State<CodesFooter> createState() => _CodesFooterState();
}

class _CodesFooterState extends State<CodesFooter> {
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
    final k = widget.controller;
    return ListenableBuilder(
      listenable: Listenable.merge([k, k.codes]),
      builder: (context, _) {
        final clears = k.codes.clearsIn;
        final sel = k.selected;
        return Container(
          key: const ValueKey('footer'),
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(border: Border(top: BorderSide(color: c.ink(c.hl)))),
          child: Row(children: [
            Text([
              '${k.visible.length} of ${k.total} codes',
              if (clears != null) 'Clipboard clears in ${clears.inSeconds}s',
            ].join(' · '), style: ClippyText.sans(12, tabular: true, color: c.ink(c.t3))),
            const Spacer(),
            if (sel != null) ...[
              const KeyHint('Paste', '↵', primary: true),
              const SizedBox(width: 20),
              const KeyHint('Copy', 'Ctrl C'),
            ],
          ]),
        );
      },
    );
  }
}
