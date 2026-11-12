import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../sync/sync_service.dart';
import '../ui/primitives.dart';
import '../ui/qr_view.dart';
import '../ui/sideways.dart';
import '../ui/tokens.dart';
import 'panel_model.dart';

/// Pair a phone (P11-01–P11-06, plan 5 Call 11): the QR, three steps and a
/// countdown; "That code timed out" with Ctrl R; the reason when it can't
/// start; "Paired with Pixel 8" with Done and Rename. No typed short code:
/// no phone can enter one.
class PairView extends StatefulWidget {
  const PairView({super.key, required this.model, required this.sync, this.onRenamePhone, this.vertical = false});
  final PanelModel model;
  final SyncService sync;

  /// F2 once paired: Settings → Devices with that phone's name editing.
  final void Function(String deviceId)? onRenamePhone;
  final bool vertical;

  @override
  State<PairView> createState() => _PairViewState();
}

class _PairViewState extends State<PairView> {
  final _focus = FocusNode(debugLabel: 'pair');
  Timer? _tick;
  late final bool _another = widget.sync.phones().isNotEmpty;

  SyncService get sync => widget.sync;
  PanelModel get m => widget.model;

  @override
  void initState() {
    super.initState();
    sync.pairing.addListener(_changed);
    if (sync.pairing.value is! Waiting) unawaited(sync.beginPairing());
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
    FocusManager.instance.addListener(_keepFocus);
  }

  void _changed() => setState(() {});

  void _keepFocus() {
    final p = FocusManager.instance.primaryFocus;
    if (p == _focus) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && FocusManager.instance.primaryFocus != _focus) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_keepFocus);
    sync.pairing.removeListener(_changed);
    _tick?.cancel();
    // Leaving before a phone connects cancels the code (P11-06).
    if (sync.pairing.value is! Paired) sync.cancelPairing();
    _focus.dispose();
    super.dispose();
  }

  void _leave() => m.closePair();

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final k = e.logicalKey, keys = HardwareKeyboard.instance;
    final state = sync.pairing.value;
    if (k == LogicalKeyboardKey.escape) {
      _leave();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.keyR && keys.isControlPressed && state is! Paired) {
      unawaited(sync.beginPairing());
      return KeyEventResult.handled;
    }
    if (state is Paired) {
      if (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) {
        _leave();
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.f2) {
        widget.onRenamePhone?.call(state.phone.deviceId);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  static String _clock(int ms) {
    final s = (ms / 1000).ceil().clamp(0, 3600);
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    final state = sync.pairing.value;
    final now = DateTime.now().millisecondsSinceEpoch;
    final waiting = state is Waiting ? state : null;
    final expired = state is Expired || (waiting != null && now > waiting.expiresAtMs);
    final title = switch (state) {
      Paired(:final phone) => 'Paired with ${phone.label}',
      Failed() => 'Couldn’t start pairing',
      _ when expired => 'That code timed out',
      _ => _another ? 'Pair another phone' : 'Pair a phone',
    };
    final muted = ClippyText.sans(13, height: 20, color: c.ink(c.t2));
    final small = ClippyText.sans(12, color: c.ink(c.t3));

    Widget tile;
    if (state is Paired) {
      tile = Container(
        width: 256,
        height: 256,
        decoration: BoxDecoration(color: c.ink(0.04), borderRadius: BorderRadius.circular(4)),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(Icons.check_rounded, size: 24, color: c.ok),
          const SizedBox(height: 8),
          Text('Paired', style: ClippyText.sans(14, weight: FontWeight.w600, color: c.fg)),
        ]),
      );
    } else if (waiting != null) {
      tile = Stack(alignment: Alignment.center, children: [
        QrView(waiting.qrJson, dim: expired, key: const ValueKey('pair-qr')),
        if (expired)
          Column(mainAxisSize: MainAxisSize.min, children: [
            Text('Code expired', style: ClippyText.sans(14, weight: FontWeight.w600, color: const Color(0xFF000000))),
            const SizedBox(height: 6),
            Text('New code Ctrl R', style: ClippyText.sans(12, color: const Color(0xFF000000))),
          ]),
      ]);
    } else {
      tile = Container(
          width: 256, height: 256, decoration: BoxDecoration(color: c.ink(0.04), borderRadius: BorderRadius.circular(4)));
    }

    final body = <Widget>[
      Text(title, maxLines: 2, style: ClippyText.sans(18, weight: FontWeight.w600, color: c.fg)),
      const SizedBox(height: 12),
      ...switch (state) {
        Paired(:final phone) => [
            Row(children: [
              Container(width: 8, height: 8, decoration: BoxDecoration(color: c.ok, shape: BoxShape.circle)),
              const SizedBox(width: 8),
              Flexible(child: Text('${phone.label} · synced just now', style: muted)),
            ]),
            const SizedBox(height: 8),
            Text('Text clips sync automatically over your network, end-to-end encrypted. '
                'Send images and files with Ctrl Shift S.', style: muted),
            const SizedBox(height: 14),
            Wrap(spacing: 6, runSpacing: 6, children: [
              PrimaryBtn('Done', keys: '↵', onPressed: _leave),
              TextBtn('Rename', keys: 'F2', onPressed: () => widget.onRenamePhone?.call(phone.deviceId)),
            ]),
          ],
        Failed(:final reason) => [
            Text(reason, style: ClippyText.sans(13, height: 20, color: c.warnt)),
            const SizedBox(height: 8),
            Text('Try again with Ctrl R.', style: muted),
          ],
        _ when expired => [
            Text('Codes last a minute. Both devices need the same Wi-Fi, and a firewall must let the phone reach this '
                'computer on TCP port 43117.', style: muted),
          ],
        _ => [
            for (final (i, step) in ['Open Clippy on your Android phone', 'Tap Pair with desktop', 'Point the camera at this code']
                .indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(width: 18, child: Text('${i + 1}', style: ClippyText.mono(12, color: c.ink(c.t3)))),
                  Expanded(child: Text(step, style: muted)),
                ]),
              ),
            const SizedBox(height: 8),
            if (waiting != null)
              Row(children: [
                Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: c.ink(c.t3)))),
                const SizedBox(width: 8),
                Flexible(
                  child: Text('Waiting for your phone · expires ${_clock(waiting.expiresAtMs - now)}',
                      style: ClippyText.sans(12, tabular: true, color: c.ink(c.t3))),
                ),
              ]),
          ],
      },
    ];
    final host = waiting == null || state is Paired ? null : 'This computer · ${waiting.hostName} · ${waiting.host}';
    final hints = state is Paired ? 'Done ↵ · Rename F2' : 'New code Ctrl R · Back Esc';

    final content = widget.vertical
        ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Center(child: tile),
            const SizedBox(height: 16),
            ...body,
            if (host != null) ...[const SizedBox(height: 12), Text(host, style: small)],
          ])
        : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            tile,
            const SizedBox(width: 32),
            SizedBox(width: 360, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: body)),
            if (host != null) ...[const SizedBox(width: 32), SizedBox(width: 300, child: Text(host, style: small))],
          ]);
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: widget.vertical
              ? SingleChildScrollView(padding: const EdgeInsets.fromLTRB(20, 16, 20, 8), child: content)
              : SidewaysScrollView(padding: const EdgeInsets.fromLTRB(20, 16, 20, 8), child: content),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
          child: Text(hints, key: const ValueKey('pair-hints'), style: small),
        ),
      ]),
    );
  }
}
