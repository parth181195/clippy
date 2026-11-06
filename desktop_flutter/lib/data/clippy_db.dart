import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import 'clip.dart';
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

  void setThumbnail(int clipId, Uint8List png) =>
      _db.execute('INSERT OR REPLACE INTO clip_thumbnails(clip_id, png_bytes) VALUES (?, ?)', [clipId, png]);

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
  List<({int id, int width, int height})> thumbnailSizes() => [
        for (final r in _db.select('SELECT clip_id, substr(png_bytes, 17, 8) AS ihdr FROM clip_thumbnails ORDER BY clip_id'))
          _sized(r['clip_id'] as int, r['ihdr']),
      ];

  static ({int id, int width, int height}) _sized(int id, Object? ihdr) {
    if (ihdr is! Uint8List || ihdr.length < 8) return (id: id, width: 0, height: 0);
    final d = ByteData.sublistView(ihdr);
    return (id: id, width: d.getUint32(0), height: d.getUint32(4));
  }

  List<ClipSummary> listClips({int limit = 50, int offset = 0}) => [
        for (final r in _db.select(
          'SELECT id, content_type, preview, source_app, is_favorite, is_pinned, created_at, source_device_name, '
          'EXISTS (SELECT 1 FROM clip_thumbnails t WHERE t.clip_id = clips.id) AS has_thumb '
          'FROM clips ORDER BY is_pinned DESC, is_favorite DESC, created_at DESC LIMIT ? OFFSET ?',
          [limit, offset],
        ))
          ClipSummary(
            id: r['id'] as int,
            type: ContentType.fromDb(r['content_type'] as String),
            preview: (r['preview'] as String?) ?? '',
            sourceApp: r['source_app'] as String?,
            isFavorite: r['is_favorite'] == 1,
            isPinned: r['is_pinned'] == 1,
            createdAt: r['created_at'] as int,
            sourceDeviceName: r['source_device_name'] as String?,
            hasThumbnail: r['has_thumb'] == 1,
          ),
      ];

  /// The newest clip by capture time, pins and favourites ignored (paste last, P04-07).
  int? newestClipId() {
    final rows = _db.select('SELECT id FROM clips ORDER BY created_at DESC, id DESC LIMIT 1');
    return rows.isEmpty ? null : rows.first['id'] as int;
  }

  ({Uint8List content, String mime})? contentFor(int id) {
    final rows = _db.select('SELECT content, mime FROM clips WHERE id = ?', [id]);
    if (rows.isEmpty) return null;
    return (content: rows.first['content'] as Uint8List, mime: rows.first['mime'] as String);
  }

  Map<String, String> settingsRows() =>
      {for (final r in _db.select('SELECT key, value FROM settings')) r['key'] as String: r['value'] as String};

  void setSetting(String key, String value) =>
      _db.execute('INSERT OR REPLACE INTO settings(key, value) VALUES (?, ?)', [key, value]);

  List<String> excludedApps() => [for (final r in _db.select('SELECT app_id FROM excluded_apps')) r['app_id'] as String];

  void close() => _db.close();
}
