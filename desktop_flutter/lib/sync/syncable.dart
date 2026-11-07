import '../capture/secret.dart';
import '../data/clip.dart';
import '../data/clippy_db.dart';

/// Text, links, code, colours and emoji travel as CLIP_NEW (P11-12).
bool textShaped(ContentType t) =>
    t == ContentType.text || t == ContentType.link || t == ContentType.code || t == ContentType.color || t == ContentType.emoji;

/// The one never-sync rule (plan 5 Call 6): text-shaped, and not what the
/// panel masks (plan 3 Call 4), revealed or not. It gates auto-sync, the
/// backfill, Send, multi-send and the outbox. 2FA codes never are clips.
bool syncable(ClipSummary c) => textShaped(c.type) && !isMaskedClip(c);

/// [syncable], with the private-key test on the whole content when the
/// preview is only its start (M5 review M7): every sync path asks this.
bool syncableIn(ClippyDb db, ClipSummary c) =>
    syncable(c) &&
    !((c.type == ContentType.text || c.type == ContentType.code) && c.byteSize > c.preview.length && db.holdsPrivateKey(c.id));

/// The history backfill (P11-10): the [limit] newest syncable clips of at
/// most 4096 bytes, oldest first; with [sinceMs], only newer ones. A skipped
/// secret's place goes to an older eligible clip.
List<int> backfillIds(ClippyDb db, {int limit = 50, int? sinceMs}) {
  final out = <int>[];
  for (var offset = 0; out.length < limit; offset += 100) {
    final page = db.textShapedPage(offset: offset, sinceMs: sinceMs);
    for (final c in page) {
      if (syncableIn(db, c)) out.add(c.id);
      if (out.length == limit) break;
    }
    if (page.length < 100) break;
  }
  return out.reversed.toList();
}
