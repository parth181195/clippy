import 'dart:async';

import '../app/mem.dart' show logLine;
import '../data/clippy_db.dart';
import 'link_preview.dart';

typedef Fetch = Future<PreviewResult> Function(Uri url);

/// Link previews (P08-01–P08-03): each new link is fetched once while the
/// setting is on, the result stored whatever it was and never retried; a
/// settings save while it's on backfills the 60 newest links without one.
class LinkPreviews {
  LinkPreviews({required this.db, required this.enabled, required this.onUpdated, Fetch? fetch, int Function()? nowMs})
      : _fetch = fetch ?? ((u) => fetchPreview(u)),
        _now = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  final ClippyDb db;
  final bool Function() enabled;

  /// A preview landed: the panel re-lists in place (P08-08).
  final void Function(int clipId) onUpdated;
  final Fetch _fetch;
  final int Function() _now;
  final _inflight = <int>{};

  /// Fetches [clipId]'s preview once; a no-op when off, already tried, or not
  /// a link.
  Future<void> ensure(int clipId) async {
    if (!enabled() || _inflight.contains(clipId)) return;
    final url = db.linkNeedingPreview(clipId);
    if (url == null) return;
    _inflight.add(clipId);
    try {
      final uri = Uri.tryParse(url.trim());
      final r = uri == null ? (status: 'error', title: null, description: null, icon: null) : await _fetch(uri);
      db.savePreview(clipId, status: r.status, title: r.title, description: r.description, icon: r.icon, nowMs: _now());
      logLine('[preview] $clipId ${r.status}');
      if (r.status == 'ok') onUpdated(clipId);
    } catch (e) {
      // The clip went while it was fetched (its row can't be saved): skip it.
      logLine('[preview] $clipId dropped: ${e.runtimeType}');
    } finally {
      _inflight.remove(clipId);
    }
  }

  /// The newest [limit] links without a preview, one after another.
  Future<void> backfill({int limit = 60}) async {
    if (!enabled() || _backfilling) return;
    _backfilling = true;
    try {
      for (final id in db.linksWithoutPreview(limit)) {
        await ensure(id);
      }
    } finally {
      _backfilling = false;
    }
  }

  /// One backfill at a time: every settings save asks for one.
  bool _backfilling = false;
}
