import 'package:flutter/material.dart';

import '../sync/transfers.dart';
import '../ui/glyphs.dart';
import '../ui/primitives.dart';
import '../ui/tokens.dart';

/// "6.1 MB", "340 KB", "12 bytes".
String sizeText(int bytes) {
  if (bytes >= 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  if (bytes >= 1024) return '${(bytes / 1024).round()} KB';
  return '$bytes bytes';
}

/// "6.1 of 9.4 MB": the unit once, the total's.
String progressText(int moved, int size) {
  if (size >= 1024 * 1024) {
    return '${(moved / (1024 * 1024)).toStringAsFixed(1)} of ${(size / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  if (size >= 1024) return '${(moved / 1024).round()} of ${(size / 1024).round()} KB';
  return '$moved of $size bytes';
}

/// The transfers pane (X§3.10 S11, P12-05): a 460 px column on the body's
/// left in the strip layouts, or rows above the footer in the docked
/// column. Done rows say so for 1.5 s; failed ones keep their reason.
class TransfersPane extends StatelessWidget {
  const TransfersPane({super.key, required this.transfers, this.vertical = false});
  final Transfers transfers;
  final bool vertical;

  static const width = 460.0;

  /// Docked, at most this many rows show; more scroll (M5 review M5).
  static const verticalRows = 4;
  static const rowHeight = 46.0;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    return ListenableBuilder(
      listenable: transfers,
      builder: (context, _) {
        final rows = transfers.rows;
        final running = rows.where((t) => t.status == TransferStatus.running).length;
        final waiting = rows.where((t) => t.status == TransferStatus.waiting).length;
        final list = [for (final t in rows) _row(c, t)];
        if (vertical) {
          return Container(
            key: const ValueKey('transfers-pane'),
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: c.ink(c.hl)))),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: rowHeight * verticalRows),
              child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: list)),
            ),
          );
        }
        return Container(
          key: const ValueKey('transfers-pane'),
          width: width,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          decoration: BoxDecoration(border: Border(right: BorderSide(color: c.ink(c.hl)))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
              Text('Transfers', style: ClippyText.sans(13, weight: FontWeight.w500, color: c.fg)),
              const SizedBox(width: 10),
              Flexible(
                child: Text('$running of ${transfers.slots} slots in use${waiting > 0 ? ' · $waiting waiting' : ''}',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: ClippyText.sans(12, color: c.ink(c.t3))),
              ),
            ]),
            const SizedBox(height: 8),
            Expanded(child: SingleChildScrollView(child: Column(children: list))),
          ]),
        );
      },
    );
  }

  Widget _row(ClippyColors c, Transfer t) {
    final failed = t.status == TransferStatus.failed, done = t.status == TransferStatus.done;
    final glyph = failed ? Glyph.warn : (t.outbound ? Glyph.up : Glyph.down);
    final where = '${t.outbound ? 'to' : 'from'} ${t.deviceName}';
    final String detail;
    if (done) {
      detail = '${t.outbound ? 'Sent' : 'Received'} · ${sizeText(t.size)}';
    } else if (failed) {
      detail = '';
    } else if (t.status == TransferStatus.waiting) {
      detail = 'Waiting for a slot';
    } else {
      final left = t.eta == null ? '' : ' · ${t.eta!.inSeconds < 1 ? '<1' : t.eta!.inSeconds} s left';
      detail = '${progressText(t.moved, t.size)}$left';
    }
    final soft = ClippyText.sans(12, tabular: true, color: c.ink(c.t3));
    return Padding(
      key: ValueKey('transfer-${t.id}'),
      padding: const EdgeInsets.only(bottom: 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
          height: 22,
          child: Row(children: [
            GlyphIcon(glyph, size: 14, color: failed ? c.warnt : c.ink(c.t2)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(t.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: ClippyText.sans(13, color: c.fg)),
            ),
            if (detail.isNotEmpty) ...[const SizedBox(width: 8), Text(detail, style: soft)],
            IconBtn(Glyph.x,
                key: ValueKey('transfer-x-${t.id}'),
                tooltip: failed || done ? 'Dismiss' : 'Cancel',
                size: 22,
                glyphSize: 12,
                onPressed: () => failed || done ? transfers.dismiss(t.id) : transfers.cancel(t.id)),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 22),
          child: failed
              ? Row(children: [
                  Flexible(
                    child: Text('${t.failure} · $where',
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: ClippyText.sans(12, color: c.warnt)),
                  ),
                  if (t.outbound) TextBtn('Retry', height: 22, onPressed: () => transfers.retry(t.id)),
                ])
              : Row(children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(1),
                      child: SizedBox(
                        height: 2,
                        child: LinearProgressIndicator(
                          value: t.size == 0 ? 0 : (done ? 1 : t.moved / t.size),
                          backgroundColor: c.ink(0.12),
                          color: c.ink(0.8),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  SizedBox(width: 72, child: Text(where, maxLines: 1, overflow: TextOverflow.ellipsis, style: soft)),
                ]),
        ),
      ]),
    );
  }
}
