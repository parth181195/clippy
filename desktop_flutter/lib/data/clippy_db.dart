import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:characters/characters.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../capture/detect.dart';
import 'clip.dart';
import 'fts.dart';
import 'schema.dart';

/// Clippy's database, opened in place: the same file and schema Electron
/// uses, so upgrading keeps history and a downgrade still works (spec §5.2).
/// Pure Dart (no Flutter imports), so `dart run` scripts can use it.
class ClippyDb {
  ClippyDb._(this._db);

  factory ClippyDb.open(String path) {
    Directory(p.dirname(path)).createSync(recursive: true);
    final db = sqlite3.open(path);
    db.execute('PRAGMA busy_timeout = 2000');
    db.execute(schemaV1);
    return ClippyDb._(db).._runMigrations();
  }

  final Database _db;

  /// `<XDG_CONFIG_HOME or ~/.config>/clippy/clippy/clippy.db`, Electron's
  /// `userData/clippy/clippy.db` on Linux.
  static String defaultPath() {
    final env = Platform.environment;
    final xdg = env['XDG_CONFIG_HOME'];
    final config = xdg != null && xdg.isNotEmpty ? xdg : p.join(env['HOME'] ?? '', '.config');
    return p.join(config, 'clippy', 'clippy', 'clippy.db');
  }

  /// Idempotent column-level migrations, ported line for line from v0.4.2
  /// `Db.runMigrations()`.
  void _runMigrations() {
    bool has(String table, String column) =>
        _db.select('PRAGMA table_info($table)').any((r) => r['name'] == column);
    void add(String sql) => _db.execute(sql);

    if (!has('paired_devices', 'last_seen')) {
      add('ALTER TABLE paired_devices ADD COLUMN last_seen INTEGER NOT NULL DEFAULT 0');
    }
    if (!has('paired_devices', 'auto_sync_outgoing')) {
      add('ALTER TABLE paired_devices ADD COLUMN auto_sync_outgoing INTEGER NOT NULL DEFAULT 1');
    }
    if (!has('paired_devices', 'device_kind')) {
      add("ALTER TABLE paired_devices ADD COLUMN device_kind TEXT NOT NULL DEFAULT 'phone'");
    }
    if (!has('paired_devices', 'primary_device')) {
      add('ALTER TABLE paired_devices ADD COLUMN primary_device INTEGER NOT NULL DEFAULT 0');
    }
    if (!has('paired_devices', 'is_revoked')) {
      add('ALTER TABLE paired_devices ADD COLUMN is_revoked INTEGER NOT NULL DEFAULT 0');
    }
    if (!has('paired_devices', 'dnd_window')) add('ALTER TABLE paired_devices ADD COLUMN dnd_window TEXT');
    if (!has('paired_devices', 'local_label')) add('ALTER TABLE paired_devices ADD COLUMN local_label TEXT');
    if (!has('paired_devices', 'device_os')) add('ALTER TABLE paired_devices ADD COLUMN device_os TEXT');
    if (!has('paired_devices', 'app_version')) add('ALTER TABLE paired_devices ADD COLUMN app_version TEXT');

    if (!has('clips', 'source_device_id')) add('ALTER TABLE clips ADD COLUMN source_device_id TEXT');
    if (!has('clips', 'source_device_name')) add('ALTER TABLE clips ADD COLUMN source_device_name TEXT');

    final done = _db.select("SELECT value FROM settings WHERE key = 'migr_excl_authenticators'");
    if (done.isEmpty) {
      _db.execute("INSERT OR IGNORE INTO excluded_apps(app_id) VALUES ('io.ente.auth'), ('ente_auth'), "
          "('com.belmoussaoui.Authenticator');"
          "INSERT OR REPLACE INTO settings(key, value) VALUES ('migr_excl_authenticators', '1');");
    }
  }

  InsertResult insertClip({
    required ContentType type,
    required Uint8List content,
    required String mime,
    required String preview,
    String? sourceApp,
    required int nowMs,
    String? sourceDeviceId,
    String? sourceDeviceName,
  }) {
    final hash = sha256.convert(content).toString();
    final existing = _db.select('SELECT id FROM clips WHERE content_hash = ?', [hash]);
    if (existing.isNotEmpty) return (id: existing.first['id'] as int, wasNew: false);
    _db.execute(
      'INSERT INTO clips(content_type, content, mime, content_hash, preview, source_app, created_at, '
      'source_device_id, source_device_name) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [type.dbName, content, mime, hash, preview, sourceApp, nowMs, sourceDeviceId, sourceDeviceName],
    );
    return (id: _db.lastInsertRowId, wasNew: true);
  }

  /// Deletes the oldest clips beyond [historySize]; favourites are never
  /// pruned, pins are (v0.4.2 behaviour, P02-15).
  int prune(int historySize) {
    final total = _db.select('SELECT count(*) AS n FROM clips').first['n'] as int;
    if (total <= historySize) return 0;
    _db.execute(
      'DELETE FROM clips WHERE id IN (SELECT id FROM clips WHERE is_favorite = 0 ORDER BY created_at ASC LIMIT ?)',
      [total - historySize],
    );
    return _db.updatedRows;
  }

  void addRepresentation(int clipId, String mime, Uint8List content) => _db.execute(
      'INSERT OR REPLACE INTO clip_representations(clip_id, mime, content) VALUES (?, ?, ?)', [clipId, mime, content]);

  void setThumbnail(int clipId, Uint8List png) {
    _db.execute('INSERT OR REPLACE INTO clip_thumbnails(clip_id, png_bytes) VALUES (?, ?)', [clipId, png]);
    if (png.length >= 24) {
      final t = _sized(clipId, Uint8List.sublistView(png, 16, 24));
      _learnThumb(clipId, (width: t.width, height: t.height));
    }
  }

  Uint8List? thumbnailFor(int clipId) {
    final rows = _db.select('SELECT png_bytes FROM clip_thumbnails WHERE clip_id = ?', [clipId]);
    return rows.isEmpty ? null : rows.first['png_bytes'] as Uint8List;
  }

  /// Image clips with no thumbnail row: phone images, which v0.4.2 stored
  /// without one (P05-17).
  List<int> imageClipsWithoutThumbnail() => [
        for (final r in _db.select("SELECT id FROM clips WHERE content_type = 'image' "
            'AND NOT EXISTS (SELECT 1 FROM clip_thumbnails t WHERE t.clip_id = clips.id) ORDER BY id'))
          r['id'] as int,
      ];

  /// Each thumbnail's size from its PNG header (bytes 17–24), without
  /// loading the image. Rows that aren't PNG come back as 0×0.
  ///
  /// It reads every thumbnail once (the start-up backfill calls it), and the
  /// list learns their sizes from it.
  List<({int id, int width, int height})> thumbnailSizes() {
    final sizes = [
      for (final r in _db.select('SELECT clip_id, substr(png_bytes, 17, 8) AS ihdr FROM clip_thumbnails ORDER BY clip_id'))
        _sized(r['clip_id'] as int, r['ihdr']),
    ];
    for (final t in sizes) {
      _learnThumb(t.id, (width: t.width, height: t.height));
    }
    return sizes;
  }

  static ({int id, int width, int height}) _sized(int id, Object? ihdr) {
    if (ihdr is! Uint8List || ihdr.length < 8) return (id: id, width: 0, height: 0);
    final d = ByteData.sublistView(ihdr);
    return (id: id, width: d.getUint32(0), height: d.getUint32(4));
  }

  // No blob is read here: `substr()` on a BLOB makes SQLite load all of it,
  // which cost ~20 MB at rest in the M2a memory gate. `length()` doesn't.
  static const _summaryColumns =
      'SELECT c.id, c.content_type, c.preview, c.source_app, c.is_favorite, c.is_pinned, c.created_at, '
      'c.source_device_name, c.mime, length(c.content) AS byte_size, '
      'EXISTS (SELECT 1 FROM clip_thumbnails t WHERE t.clip_id = c.id) AS has_thumb '
      'FROM clips c';
  static const _panelOrder = ' ORDER BY c.is_pinned DESC, c.is_favorite DESC, c.created_at DESC';

  /// With link previews on: the title and whether there's an icon, never
  /// the icon itself (P08-08).
  static const _previewColumns =
      'SELECT c.id, c.content_type, c.preview, c.source_app, c.is_favorite, c.is_pinned, c.created_at, '
      'c.source_device_name, c.mime, length(c.content) AS byte_size, '
      'EXISTS (SELECT 1 FROM clip_thumbnails t WHERE t.clip_id = c.id) AS has_thumb, '
      "lp.title AS preview_title, lp.favicon_png IS NOT NULL AS has_favicon "
      "FROM clips c LEFT JOIN link_previews lp ON lp.clip_id = c.id AND lp.status = 'ok'";

  /// Image sizes learnt without a query reading blobs: from thumbnails this
  /// process wrote or measured ([setThumbnail], [thumbnailSizes]).
  final _thumbSize = <int, ({int width, int height})>{};

  /// Content sizes read once each (the stage's W × H, [imageSize]).
  final _contentSize = <int, ({int width, int height})?>{};

  static final _sizePreview = RegExp(r'^Image (\d+)×(\d+)$');

  /// "Image 1280×400", as the Flutter pipeline writes it. Electron wrote
  /// "Image N bytes", which says nothing about the size.
  static ({int width, int height})? _previewSize(String? preview) {
    final m = _sizePreview.firstMatch(preview ?? '');
    return m == null ? null : (width: int.parse(m[1]!), height: int.parse(m[2]!));
  }

  void _learnThumb(int id, ({int width, int height}) size) {
    if (size.width > 0 && size.height > 0) _thumbSize[id] = size;
  }

  ClipSummary _summary(Row r) {
    final id = r['id'] as int;
    final type = ContentType.fromDb(r['content_type'] as String);
    final thumb = type == ContentType.image ? _previewSize(r['preview'] as String?) ?? _thumbSize[id] : null;
    return ClipSummary(
      id: id,
      type: type,
      preview: (r['preview'] as String?) ?? '',
      sourceApp: r['source_app'] as String?,
      isFavorite: r['is_favorite'] == 1,
      isPinned: r['is_pinned'] == 1,
      createdAt: r['created_at'] as int,
      sourceDeviceName: r['source_device_name'] as String?,
      hasThumbnail: r['has_thumb'] == 1,
      mime: r['mime'] as String,
      byteSize: r['byte_size'] as int,
      thumbWidth: thumb?.width,
      thumbHeight: thumb?.height,
      previewTitle: r['preview_title'] as String?,
      hasFavicon: r['has_favicon'] == 1,
    );
  }

  List<ClipSummary> listClips({int limit = 50, int offset = 0}) =>
      [for (final r in _db.select('$_summaryColumns$_panelOrder LIMIT ? OFFSET ?', [limit, offset])) _summary(r)];

  /// One clip's summary, listed or not.
  ClipSummary? summaryOf(int id) {
    final rows = _db.select('$_summaryColumns WHERE c.id = ?', [id]);
    return rows.isEmpty ? null : _summary(rows.first);
  }

  /// What the panel lists (v0.4.2 `clip:list`): pinned, then favourites, then
  /// newest, at most [limit] (P02-01); search, type and favourites combine
  /// (P02-03).
  List<ClipSummary> queryClips(ClipQuery q, {int limit = 500}) {
    final where = <String>[];
    final args = <Object?>[];
    final fts = ftsQuery(q.text);
    if (fts != null) {
      where.add('c.id IN (SELECT rowid FROM clips_fts WHERE clips_fts MATCH ?)');
      args.add(fts);
    }
    if (q.type != null) {
      where.add('c.content_type = ?');
      args.add(q.type!.dbName);
    }
    if (q.favouritesOnly) where.add('c.is_favorite = 1');
    final cols = q.previews ? _previewColumns : _summaryColumns;
    final sql = '$cols${where.isEmpty ? '' : ' WHERE ${where.join(' AND ')}'}$_panelOrder LIMIT ?';
    return [for (final r in _db.select(sql, [...args, limit])) _summary(r)];
  }

  /// Whole-history counts: the placeholder and the Ctrl+P type menu.
  ({int total, int favourites, Map<ContentType, int> byType}) counts() {
    final byType = {for (final t in ContentType.values) t: 0};
    var total = 0;
    for (final r in _db.select('SELECT content_type, count(*) AS n FROM clips GROUP BY content_type')) {
      byType[ContentType.fromDb(r['content_type'] as String)] = r['n'] as int;
      total += r['n'] as int;
    }
    final favourites = _db.select('SELECT count(*) AS n FROM clips WHERE is_favorite = 1').first['n'] as int;
    return (total: total, favourites: favourites, byType: byType);
  }

  bool toggleFavorite(int id) => _toggle(id, 'is_favorite');
  bool togglePin(int id) => _toggle(id, 'is_pinned');

  bool _toggle(int id, String column) {
    _db.execute('UPDATE clips SET $column = 1 - $column WHERE id = ?', [id]);
    final rows = _db.select('SELECT $column AS v FROM clips WHERE id = ?', [id]);
    return rows.isNotEmpty && rows.first['v'] == 1;
  }

  /// Deletes a clip. A pinned or favourite one is refused unless [force]
  /// (P02-16); returns whether it was deleted.
  bool deleteClip(int id, {bool force = false}) {
    if (!force) {
      final rows = _db.select('SELECT is_pinned, is_favorite FROM clips WHERE id = ?', [id]);
      if (rows.isEmpty) return false;
      if (rows.first['is_pinned'] == 1 || rows.first['is_favorite'] == 1) return false;
    }
    _db.execute('DELETE FROM clips WHERE id = ?', [id]);
    return _db.updatedRows > 0;
  }

  /// Clips Clear history would delete: all but pinned and favourites.
  int clearableCount() =>
      _db.select('SELECT COUNT(*) AS n FROM clips WHERE is_favorite = 0 AND is_pinned = 0').first['n'] as int;

  /// A link clip's URL when it has no preview yet (P08-02: fetched once).
  String? linkNeedingPreview(int id) {
    final rows = _db.select(
        "SELECT c.preview FROM clips c WHERE c.id = ? AND c.content_type = 'link' "
        'AND NOT EXISTS (SELECT 1 FROM link_previews lp WHERE lp.clip_id = c.id)',
        [id]);
    return rows.isEmpty ? null : rows.first['preview'] as String?;
  }

  /// The newest links without a preview (P08-03's backfill).
  List<int> linksWithoutPreview(int limit) => [
        for (final r in _db.select(
            "SELECT id FROM clips c WHERE content_type = 'link' "
            'AND NOT EXISTS (SELECT 1 FROM link_previews lp WHERE lp.clip_id = c.id) ORDER BY created_at DESC LIMIT ?',
            [limit]))
          r['id'] as int,
      ];

  /// v0.4.2's row: og_image always NULL (P08-07).
  void savePreview(int id, {required String status, String? title, String? description, Uint8List? icon, required int nowMs}) =>
      _db.execute(
          'INSERT OR REPLACE INTO link_previews(clip_id, title, description, favicon_png, og_image, fetched_at, status) '
          'VALUES (?, ?, ?, ?, NULL, ?, ?)',
          [id, title, description, icon, nowMs, status]);

  /// One link's icon, for its tile colour.
  Uint8List? faviconOf(int id) {
    final rows = _db.select('SELECT favicon_png FROM link_previews WHERE clip_id = ?', [id]);
    return rows.isEmpty ? null : rows.first['favicon_png'] as Uint8List?;
  }

  // 2FA codes (otp_codes, v0.4.2's table): only lib/codes/ calls these.

  /// Pinned first, then position, then issuer A–Z (P09-11).
  List<Row> otpRows() =>
      _db.select('SELECT * FROM otp_codes ORDER BY pinned DESC, position ASC, issuer COLLATE NOCASE ASC').toList();

  Row? otpRow(int id) {
    final r = _db.select('SELECT * FROM otp_codes WHERE id = ?', [id]);
    return r.isEmpty ? null : r.first;
  }

  int otpCount() => _db.select('SELECT count(*) AS n FROM otp_codes').first['n'] as int;

  bool otpExists(String fingerprint, String issuer, String account) => _db.select(
      'SELECT 1 FROM otp_codes WHERE secret_fp = ? AND issuer = ? COLLATE NOCASE AND account = ? COLLATE NOCASE',
      [fingerprint, issuer.trim(), account.trim()]).isNotEmpty;

  int insertOtp(
      {required String issuer,
      required String account,
      required String kind,
      required String algorithm,
      required int digits,
      required int period,
      required int counter,
      required Uint8List secretEnc,
      required String fingerprint,
      bool pinned = false,
      num position = 0,
      List<String> tags = const [],
      String? note,
      required int nowMs}) {
    final next = _db.select('SELECT coalesce(max(position), -1) + 1 AS n FROM otp_codes').first['n'] as int;
    _db.execute(
        'INSERT INTO otp_codes(issuer, account, kind, algorithm, digits, period, counter, secret_enc, secret_fp, pinned, '
        'position, tags_json, note, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [issuer, account, kind, algorithm, digits, period, counter, secretEnc, fingerprint, pinned ? 1 : 0,
          (next + position).round(), jsonEncode(tags), note, nowMs]);
    return _db.lastInsertRowId;
  }

  void updateOtp(int id, {String? issuer, bool? pinned, int? counter, int? lastUsedAt}) {
    if (issuer != null) _db.execute('UPDATE otp_codes SET issuer = ? WHERE id = ?', [issuer, id]);
    if (pinned != null) _db.execute('UPDATE otp_codes SET pinned = ? WHERE id = ?', [pinned ? 1 : 0, id]);
    if (counter != null) _db.execute('UPDATE otp_codes SET counter = ? WHERE id = ?', [counter, id]);
    if (lastUsedAt != null) _db.execute('UPDATE otp_codes SET last_used_at = ? WHERE id = ?', [lastUsedAt, id]);
  }

  void deleteOtp(int id) => _db.execute('DELETE FROM otp_codes WHERE id = ?', [id]);

  void reorderOtps(List<int> ids) {
    _db.execute('BEGIN');
    try {
      for (final (i, id) in ids.indexed) {
        _db.execute('UPDATE otp_codes SET position = ? WHERE id = ?', [i, id]);
      }
      _db.execute('COMMIT');
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  /// Moves a clip to the top by its time (a repeated colour pick, P07-09).
  void bumpClip(int id, int nowMs) => _db.execute('UPDATE clips SET created_at = ? WHERE id = ?', [nowMs, id]);

  /// Settings → Clear history (P02-19): v0.4.2's query, keeping pinned and
  /// favourites. Returns how many went.
  int clearHistory() {
    _db.execute('DELETE FROM clips WHERE is_favorite = 0 AND is_pinned = 0');
    return _db.updatedRows;
  }

  /// Deletes each clip that isn't pinned or a favourite (P04-14).
  ({int deleted, int kept}) deleteMany(Iterable<int> ids) {
    var deleted = 0, kept = 0;
    for (final id in ids) {
      deleteClip(id) ? deleted++ : kept++;
    }
    return (deleted: deleted, kept: kept);
  }

  /// An edited copy (v0.4.2 `clip:save-edited`, P05-04): the original's type
  /// and mime, source "Clippy (edited)". Existing content dedupes to its clip.
  ///
  /// If the original was pruned while it was being edited, [fallback] (the
  /// type and mime the editor opened with) keeps the copy right.
  InsertResult saveEdited(int originalId, String text,
      {required int nowMs, ({ContentType type, String mime})? fallback}) {
    final rows = _db.select('SELECT content_type, mime FROM clips WHERE id = ?', [originalId]);
    if (rows.isEmpty) {
      if (fallback == null) throw StateError('clip $originalId not found');
      return insertClip(type: fallback.type, content: utf8.encode(text), mime: fallback.mime,
          preview: _preview(text), sourceApp: 'Clippy (edited)', nowMs: nowMs);
    }
    final type = ContentType.fromDb(rows.first['content_type'] as String);
    if (!_editable.contains(type)) throw StateError('${type.name} clips are not editable');
    return insertClip(type: type, content: utf8.encode(text), mime: rows.first['mime'] as String,
        preview: _preview(text), sourceApp: 'Clippy (edited)', nowMs: nowMs);
  }

  static const _editable = {ContentType.text, ContentType.link, ContentType.code, ContentType.color, ContentType.emoji};

  /// Merge (v0.4.2 `clip:merge`, P04-13): the text-shaped clips among [ids],
  /// in that order, joined by newlines into a new clip typed again, source
  /// "Clippy (merged)". Null with fewer than two. The originals stay.
  InsertResult? merge(List<int> ids, {required int nowMs}) {
    final parts = <String>[];
    for (final id in ids) {
      if (textOf(id) case final t?) parts.add(t);
    }
    if (parts.length < 2) return null;
    final text = parts.join('\n');
    return insertClip(type: detectText(text, null), content: utf8.encode(text), mime: 'text/plain',
        preview: _preview(text), sourceApp: 'Clippy (merged)', nowMs: nowMs);
  }

  static String _preview(String text) => text.length > 280 ? text.substring(0, 280) : text;

  /// The custom actions for a type, in order (PX-32).
  List<ClipAction> actionsFor(ContentType type) => [
        for (final r in _db.select(
            'SELECT id, label, kind, params_json, is_default FROM clip_actions WHERE content_type = ? '
            'ORDER BY sort_order, id',
            [type.dbName]))
          _action(r),
      ];

  static ClipAction _action(Row r) {
    final params = (jsonDecode(r['params_json'] as String? ?? '{}') as Map?) ?? const {};
    return ClipAction(
      id: r['id'] as int,
      label: r['label'] as String,
      kind: r['kind'] as String,
      command: params['command'] as String?,
      args: [for (final a in (params['args'] as List?) ?? const []) '$a'],
      isDefault: r['is_default'] == 1,
    );
  }

  /// Adds a custom action at the end of its type's list (Settings → Actions,
  /// M2b), stored the way v0.4.2 stores them (PX-32).
  int insertAction({required ContentType type, required String label, String kind = 'run_command', String? command,
      List<String> args = const []}) {
    final next = _db.select('SELECT coalesce(max(sort_order), -1) + 1 AS n FROM clip_actions WHERE content_type = ?',
        [type.dbName]).first['n'] as int;
    _db.execute(
        'INSERT INTO clip_actions(content_type, label, kind, params_json, is_default, sort_order) VALUES (?, ?, ?, ?, 0, ?)',
        [type.dbName, label, kind, jsonEncode({'command': ?command, 'args': args}), next]);
    return _db.lastInsertRowId;
  }

  /// Settings → Actions' Remove (PX-14). The type's built-in action stays:
  /// v0.4.2 hid its Remove; here the database refuses it too.
  bool deleteAction(int id) {
    _db.execute("DELETE FROM clip_actions WHERE id = ? AND is_default = 0 AND kind != 'open_url'", [id]);
    return _db.updatedRows > 0;
  }

  /// An image clip's real size: from its preview when the Flutter pipeline
  /// wrote one, else from its content's PNG header, read once and remembered
  /// (a clip's content never changes). Null for anything that isn't a PNG.
  ({int width, int height})? imageSize(int id) {
    if (_contentSize.containsKey(id)) return _contentSize[id];
    final p = _db.select('SELECT preview FROM clips WHERE id = ?', [id]);
    if (p.isEmpty) return null;
    final fromPreview = _previewSize(p.first['preview'] as String?);
    return _contentSize[id] = fromPreview ?? _readImageSize(id);
  }

  ({int width, int height})? _readImageSize(int id) {
    final rows = _db.select("SELECT substr(content, 1, 8) = x'89504E470D0A1A0A' AS png, substr(content, 17, 8) AS ihdr "
        'FROM clips WHERE id = ?', [id]);
    if (rows.isEmpty || rows.first['png'] != 1) return null;
    final s = _sized(id, rows.first['ihdr']);
    return (width: s.width, height: s.height);
  }

  /// The newest clip by capture time, pins and favourites ignored (paste last, P04-07).
  int? newestClipId() {
    final rows = _db.select('SELECT id FROM clips ORDER BY created_at DESC, id DESC LIMIT 1');
    return rows.isEmpty ? null : rows.first['id'] as int;
  }

  /// A text-shaped clip's text; null for anything else, whose content isn't
  /// read at all (final review I4: paste all and merge).
  /// A text clip's length in characters (graphemes), counted once: a clip's
  /// content never changes, and the selected row's capsule and Spotlight
  /// ask on every rebuild (final review).
  int? textLength(int id) {
    if (_textLength.containsKey(id)) return _textLength[id];
    return _textLength[id] = textOf(id)?.characters.length;
  }

  final _textLength = <int, int?>{};

  String? textOf(int id) {
    final rows = _db.select("SELECT content FROM clips WHERE id = ? AND mime LIKE 'text/%'", [id]);
    return rows.isEmpty ? null : utf8.decode(rows.first['content'] as Uint8List, allowMalformed: true);
  }

  ({Uint8List content, String mime})? contentFor(int id) {
    final rows = _db.select('SELECT content, mime FROM clips WHERE id = ?', [id]);
    if (rows.isEmpty) return null;
    return (content: rows.first['content'] as Uint8List, mime: rows.first['mime'] as String);
  }

  Map<String, String> settingsRows() =>
      {for (final r in _db.select('SELECT key, value FROM settings')) r['key'] as String: r['value'] as String};

  /// Writes [rows] in one transaction (v0.4.2 `settings:save`, PX-24).
  void setSettings(Map<String, String> rows) {
    if (rows.isEmpty) return;
    _db.execute('BEGIN');
    try {
      for (final e in rows.entries) {
        _db.execute('INSERT OR REPLACE INTO settings(key, value) VALUES (?, ?)', [e.key, e.value]);
      }
      _db.execute('COMMIT');
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  void setSetting(String key, String value) =>
      _db.execute('INSERT OR REPLACE INTO settings(key, value) VALUES (?, ?)', [key, value]);

  /// Settings → Exclusions' Add (P06-07): trimmed and lower-cased, as
  /// v0.4.2 stores it. False when empty or already there.
  bool addExcludedApp(String id) {
    final v = id.trim().toLowerCase();
    if (v.isEmpty) return false;
    _db.execute('INSERT OR IGNORE INTO excluded_apps(app_id) VALUES (?)', [v]);
    return _db.updatedRows > 0;
  }

  void removeExcludedApp(String id) => _db.execute('DELETE FROM excluded_apps WHERE app_id = ?', [id]);

  List<String> excludedApps() => [for (final r in _db.select('SELECT app_id FROM excluded_apps')) r['app_id'] as String];

  void close() => _db.close();
}
