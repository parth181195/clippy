import 'package:flutter/material.dart';

import '../ui/glyphs.dart';
import '../ui/primitives.dart';
import '../ui/tokens.dart';
import 'codes_service.dart';
import 'otp.dart';

const codeCardWidth = 248.0;
const codeCardHeight = 232.0;

/// "123 456", "1234 5678", "1234 567": 3+3 or 4+4 (P09-04), else halves.
String groupCode(String code) {
  if (code.length < 6) return code;
  final half = (code.length + 1) ~/ 2;
  return '${code.substring(0, half)} ${code.substring(half)}';
}

const _tiles = [
  Color(0xFF3B6FD8), Color(0xFF7A3B7E), Color(0xFF55557A), Color(0xFF8A4FD8), Color(0xFF2E9C82), Color(0xFF4F7EB0),
  Color(0xFFB0644F), Color(0xFF4F9EB0),
];

/// An issuer's monogram colour, from its name.
Color issuerColour(String issuer) {
  var h = 0;
  for (final r in issuer.toLowerCase().runes) {
    h = (h * 31 + r) & 0x7fffffff;
  }
  return _tiles[h % _tiles.length];
}

/// A two-factor code as a card (plan 4 Call 3): the issuer, the code large
/// in mono, the countdown bar and seconds, the next code in the last 5 s,
/// quiet tags. Selected, it takes the stage's inversion.
class CodeCard extends StatelessWidget {
  const CodeCard({super.key, required this.entry, required this.now, this.selected = false, this.masked = false,
      this.status, this.onTap, this.onNext, this.brokenText = 'Needs re-import'});

  /// What a code that can't be generated says: "Needs re-import" only when
  /// the key is there and this secret won't decrypt (final review, M4).
  final String brokenText;
  final CodeEntry entry;
  final CodeNow? now;
  final bool selected, masked;
  final String? status;
  final VoidCallback? onTap, onNext;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    final ink = selected ? c.stagefg : c.fg;
    final soft = selected ? c.stagefg.withValues(alpha: 0.62) : c.ink(c.t3);
    final n = now;
    final left = n?.remaining ?? 0;
    final urgent = entry.kind != OtpKind.hotp && left > 0 && left <= 5;
    final hideCode = masked && !selected;
    final Widget code = n == null || n.broken
        ? Text(brokenText, style: ClippyText.sans(15, weight: FontWeight.w500, color: c.warnt))
        : Text(hideCode ? groupCode('•' * entry.digits) : groupCode(n.code ?? ''),
            key: const ValueKey('code-digits'),
            maxLines: 1,
            style: ClippyText.mono(34, height: 40, weight: FontWeight.w600, color: ink).copyWith(letterSpacing: 1));
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: codeCardWidth,
        height: codeCardHeight,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: selected ? c.stage : c.card,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: selected ? c.stage : c.ink(0.06)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              width: 28,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: issuerColour(entry.issuer), borderRadius: BorderRadius.circular(6)),
              child: Text(entry.issuer.isEmpty ? '?' : entry.issuer.characters.first.toUpperCase(),
                  style: ClippyText.sans(15, weight: FontWeight.w600, color: const Color(0xFFFFFFFF))),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(entry.issuer,
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: ClippyText.sans(15, weight: FontWeight.w600, color: ink)),
                if (entry.account.isNotEmpty)
                  Text(entry.account, maxLines: 1, overflow: TextOverflow.ellipsis, style: ClippyText.sans(12, color: soft)),
              ]),
            ),
            if (entry.kind != OtpKind.totp) ...[
              const SizedBox(width: 6),
              Text(entry.kind == OtpKind.hotp ? 'HOTP' : 'Steam', style: ClippyText.sans(11, color: soft)),
            ],
            if (entry.pinned) ...[const SizedBox(width: 6), GlyphIcon(Glyph.pin, size: 12, color: soft, filled: true)],
          ]),
          const SizedBox(height: 18),
          code,
          if (hideCode) Text('Select to reveal', style: ClippyText.sans(12, color: soft)),
          const SizedBox(height: 10),
          if (entry.kind == OtpKind.hotp)
            Row(children: [
              Expanded(
                child: Text('counter #${entry.counter}',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: ClippyText.sans(12, tabular: true, color: soft)),
              ),
              if (onNext != null) Flexible(child: TextBtn('Next', keys: 'Ctrl N', onPressed: onNext)),
            ])
          else if (n != null && !n.broken) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(1),
              child: SizedBox(
                height: 2,
                child: LinearProgressIndicator(
                  value: left / entry.period,
                  backgroundColor: selected ? c.stagefg.withValues(alpha: 0.12) : c.ink(0.12),
                  color: urgent ? c.warnt : (selected ? c.stagefg : c.ink(c.t2)),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Row(children: [
              Text('${left}s', style: ClippyText.sans(12, tabular: true, color: urgent ? c.warnt : soft)),
              const Spacer(),
              if (n.next case final next? when !hideCode)
                Flexible(
                  child: Text('next ${groupCode(next)}',
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: ClippyText.mono(13, color: soft)),
                ),
            ]),
          ],
          const Spacer(),
          Text(status ?? entry.tags.take(2).join(' · '),
              maxLines: 1, overflow: TextOverflow.ellipsis,
              style: ClippyText.sans(12, color: status != null ? ink : soft)),
        ]),
      ),
    );
  }
}
