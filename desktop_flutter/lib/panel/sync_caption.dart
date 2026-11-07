import 'dart:async';

import 'package:flutter/material.dart';

import '../sync/sync_service.dart';
import '../ui/primitives.dart';
import '../ui/tokens.dart';
import 'clip_meta.dart' show relativeTime;

/// The footer's sync caption (X§3.4, plan 5 Call 11): first match wins.
sealed class SyncCaption {
  const SyncCaption();
}

class CaptionPaused extends SyncCaption {
  const CaptionPaused(this.connected);
  final String? connected;
}

class CaptionPairing extends SyncCaption {
  const CaptionPairing();
}

/// Not responding, clips that didn't send, or a refusal ([refused]: Details).
class CaptionFailure extends SyncCaption {
  const CaptionFailure(this.text, {this.refused = false});
  final String text;
  final bool refused;
}

class CaptionConnected extends SyncCaption {
  const CaptionConnected(this.name, {this.others = 0, this.lastMs});
  final String name;
  final int others;
  final int? lastMs;
}

class CaptionOffline extends SyncCaption {
  const CaptionOffline(this.name, {this.lastSeenMs, this.waiting = 0});
  final String name;
  final int? lastSeenMs;
  final int waiting;
}

class CaptionNone extends SyncCaption {
  const CaptionNone();
}

String _clips(int n) => '$n ${n == 1 ? 'clip' : 'clips'}';

/// The caption for what [sync] knows now.
SyncCaption captionFor(SyncService sync, {required bool paused}) {
  final phones = sync.phones();
  final connected = [for (final p in phones) if (p.connected) p];
  connected.sort((a, b) => (b.lastActivityMs ?? 0).compareTo(a.lastActivityMs ?? 0));
  if (paused) return CaptionPaused(connected.firstOrNull?.device.label);
  final pairing = sync.pairing.value;
  if (pairing is Waiting && DateTime.now().millisecondsSinceEpoch <= pairing.expiresAtMs) return const CaptionPairing();
  for (final p in phones) {
    final name = p.device.label;
    if (p.notResponding) return CaptionFailure('$name isn’t responding · ${_clips(p.waiting)} waiting');
    final problem = p.problem;
    if (problem != null) {
      final why = problem.replaceFirst(RegExp(r'^Refused:\s*'), '').replaceFirst('$name’s ', 'its ').replaceFirst("$name's ", 'its ');
      return CaptionFailure('$name was refused · $why', refused: true);
    }
  }
  if (sync.portInUse && phones.isNotEmpty) {
    return CaptionFailure('Can’t reach your phone · port ${sync.port} is in use by another program');
  }
  if (connected.isNotEmpty) {
    final first = connected.first;
    return CaptionConnected(first.device.label, others: connected.length - 1, lastMs: first.lastActivityMs);
  }
  if (phones.isEmpty) return const CaptionNone();
  final latest = (phones.toList()..sort((a, b) => b.device.lastSeen.compareTo(a.device.lastSeen))).first;
  return CaptionOffline(latest.device.label, lastSeenMs: latest.device.lastSeen == 0 ? null : latest.device.lastSeen, waiting: latest.waiting);
}

/// "just now" under 5 s, then "N s ago", then the cards' steps.
String agoText(int ms, DateTime now) {
  final d = now.difference(DateTime.fromMillisecondsSinceEpoch(ms));
  if (d.inSeconds < 5) return 'just now';
  if (d.inSeconds < 60) return '${d.inSeconds} s ago';
  final r = relativeTime(ms, now);
  return r.isEmpty ? r : r[0].toLowerCase() + r.substring(1);
}

/// The caption: a dot, the text (opens Devices) and a link (Pair, Retry or
/// Details). It re-ticks every 5 s while shown.
class SyncCaptionView extends StatefulWidget {
  const SyncCaptionView(
      {super.key, required this.caption, this.listenable, this.onDevices, this.onPair, this.onRetry, this.now});
  final SyncCaption Function() caption;
  final Listenable? listenable;
  final VoidCallback? onDevices, onPair, onRetry;
  final DateTime Function()? now;

  @override
  State<SyncCaptionView> createState() => _SyncCaptionViewState();
}

class _SyncCaptionViewState extends State<SyncCaptionView> {
  late final Timer _tick = Timer.periodic(const Duration(seconds: 5), (_) => setState(() {}));

  @override
  void initState() {
    super.initState();
    widget.listenable?.addListener(_changed);
    _tick;
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    widget.listenable?.removeListener(_changed);
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    final now = (widget.now ?? DateTime.now)();
    final cap = widget.caption();
    final (dot, text, warn, link, onLink) = switch (cap) {
      CaptionPaused(:final connected) =>
        (DotState.warn, connected == null ? 'Capture paused' : 'Capture paused · $connected connected', true, null, null),
      CaptionPairing() => (DotState.hollow, 'Waiting for a phone to pair', false, null, null),
      CaptionFailure(:final text, :final refused) =>
        (DotState.warn, text, true, refused ? 'Details' : 'Retry', refused ? widget.onDevices : widget.onRetry),
      CaptionConnected(:final name, :final others, :final lastMs) => (
          DotState.ok,
          '$name${others > 0 ? ' + $others' : ''} · synced ${lastMs == null ? 'just now' : agoText(lastMs, now)}',
          false,
          null,
          null
        ),
      CaptionOffline(:final name, :final lastSeenMs, :final waiting) => (
          DotState.hollow,
          '$name offline${lastSeenMs == null ? '' : ' · last seen ${agoText(lastSeenMs, now)}'}'
              '${waiting > 0 ? ' · ${_clips(waiting)} waiting' : ''}',
          false,
          null,
          null
        ),
      CaptionNone() => (DotState.hollow, 'No phone paired ·', false, 'Pair', widget.onPair),
    };
    final style = ClippyText.sans(12, color: warn ? c.warnt : c.ink(c.t3));
    return Row(mainAxisSize: MainAxisSize.min, children: [
      StateDot(dot),
      const SizedBox(width: 8),
      Flexible(
        child: GestureDetector(
          key: const ValueKey('sync-caption'),
          onTap: cap is CaptionNone ? null : widget.onDevices,
          child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
        ),
      ),
      if (link != null && onLink != null) ...[
        const SizedBox(width: 4),
        TextBtn(link, height: 22, onPressed: onLink),
      ],
    ]);
  }
}
