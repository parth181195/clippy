import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../data/clippy_db.dart';

const releasesApi = 'https://api.github.com/repos/parth181195/clippy/releases/latest';
const repoUrl = 'https://github.com/parth181195/clippy';

/// v0.4.2's `UpdateInfo`, stored as JSON in the `update_info` settings row,
/// so either version reads the other's (P14-03).
class UpdateInfo {
  const UpdateInfo(
      {required this.ok,
      required this.current,
      this.latest,
      this.newer = false,
      this.url,
      required this.checkedAt,
      this.error});
  final bool ok, newer;
  final String current;
  final String? latest, url, error;
  final int checkedAt;

  String toJson() => jsonEncode({
        'ok': ok,
        'current': current,
        'latest': latest,
        'newer': newer,
        'url': url,
        'checkedAt': checkedAt,
        'error': ?error,
      });

  static UpdateInfo? fromJson(String? s) {
    if (s == null) return null;
    try {
      final m = jsonDecode(s) as Map<String, Object?>;
      return UpdateInfo(
          ok: m['ok'] == true,
          current: m['current'] as String? ?? '',
          latest: m['latest'] as String?,
          newer: m['newer'] == true,
          url: m['url'] as String?,
          checkedAt: (m['checkedAt'] as num?)?.toInt() ?? 0,
          error: m['error'] as String?);
    } catch (_) {
      return null;
    }
  }
}

/// v0.4.2's compare: numeric parts, and a pre-release sorts before its release.
int compareSemver(String a, String b) {
  ({List<int> nums, String? pre}) parse(String v) {
    final t = v.trim().replaceFirst(RegExp('^v', caseSensitive: false), '');
    final i = t.indexOf('-');
    final core = i < 0 ? t : t.substring(0, i);
    return (nums: [for (final n in core.split('.')) int.tryParse(n) ?? 0], pre: i < 0 ? null : t.substring(i + 1));
  }

  final x = parse(a), y = parse(b);
  for (var i = 0; i < (x.nums.length > y.nums.length ? x.nums.length : y.nums.length); i++) {
    final d = (i < x.nums.length ? x.nums[i] : 0) - (i < y.nums.length ? y.nums[i] : 0);
    if (d != 0) return d.sign;
  }
  if (x.pre == y.pre) return 0;
  if (x.pre == null) return 1;
  if (y.pre == null) return -1;
  return x.pre!.compareTo(y.pre!).sign;
}

typedef HttpGet = Future<({int status, String body})> Function(Uri url);

/// About's "Check now" and "Check daily" (P14-03, P14-04): GitHub's latest
/// release, 5 s at most; newer only with a Linux build among its assets
/// (§9, P14-05). Daily: 30 s after launch, then every 6 h, only when the
/// last check is over 24 h old. Isolated runs ask only CLIPPY_UPDATE_URL.
class UpdateCheck extends ChangeNotifier {
  UpdateCheck({
    required this.db,
    required this.current,
    required this.daily,
    Map<String, String>? env,
    HttpGet? get,
    int Function()? nowMs,
    this.firstAfter = const Duration(seconds: 30),
    this.every = const Duration(hours: 6),
  })  : _get = get ?? ((u) => _httpGet(u, 'Clippy/$current')),
        _now = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch) {
    final e = env ?? Platform.environment;
    _api = e['CLIPPY_UPDATE_URL'] != null
        ? Uri.parse(e['CLIPPY_UPDATE_URL']!)
        : (e['CLIPPY_ISOLATED'] == '1' ? null : Uri.parse(releasesApi));
    _last = UpdateInfo.fromJson(db.settingsRows()['update_info']);
  }

  final ClippyDb db;
  final String current;
  final bool Function() daily;
  final Duration firstAfter, every;
  final HttpGet _get;
  final int Function() _now;
  Uri? _api;
  UpdateInfo? _last;
  bool _checking = false;
  Timer? _timer;

  UpdateInfo? get last => _last;
  bool get checking => _checking;

  static const _day = 24 * 60 * 60 * 1000;

  Future<UpdateInfo> check() async {
    _checking = true;
    notifyListeners();
    final at = _now();
    UpdateInfo info;
    final api = _api;
    try {
      if (api == null) throw const SocketException('no network in isolated runs');
      final r = await _get(api).timeout(const Duration(seconds: 6)); // the client's own 5 s comes first
      if (r.status != 200) {
        info = UpdateInfo(ok: false, current: current, checkedAt: at, error: 'GitHub answered ${r.status}');
      } else {
        final m = jsonDecode(r.body) as Map<String, Object?>;
        final latest = (m['tag_name'] as String?)?.replaceFirst(RegExp('^v', caseSensitive: false), '');
        final assets = [for (final a in (m['assets'] as List?) ?? const []) if (a is Map) '${a['name']}'];
        final linux = assets.any((n) => n.endsWith('.deb'));
        info = UpdateInfo(
            ok: true,
            current: current,
            latest: latest,
            newer: latest != null && linux && compareSemver(latest, current) > 0,
            url: m['html_url'] as String?,
            checkedAt: at);
      }
    } on TimeoutException {
      info = UpdateInfo(ok: false, current: current, checkedAt: at, error: 'Timed out');
    } catch (_) {
      info = UpdateInfo(ok: false, current: current, checkedAt: at, error: 'Offline or blocked');
    }
    _last = info;
    _checking = false;
    db.setSetting('update_info', info.toJson());
    notifyListeners();
    return info;
  }

  void _maybe() {
    if (!daily()) return;
    final last = _last;
    if (last == null || _now() - last.checkedAt > _day) unawaited(check());
  }

  /// The daily check's timers (call once at start, and again when the
  /// setting changes).
  void start() {
    _timer?.cancel();
    _timer = null;
    if (!daily()) return;
    _timer = Timer(firstAfter, () {
      _maybe();
      _timer = Timer.periodic(every, (_) => _maybe());
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  static Future<({int status, String body})> _httpGet(Uri url, String agent) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 5)
      ..userAgent = agent;
    try {
      // The timeout is inside, so the client is closed even when a server
      // accepts and stalls (plan 7 final review).
      return await () async {
        final req = await client.getUrl(url);
        req.headers.set('accept', 'application/vnd.github+json');
        final res = await req.close();
        final body = await utf8.decoder.bind(res).join();
        return (status: res.statusCode, body: body);
      }()
          .timeout(const Duration(seconds: 5));
    } finally {
      client.close(force: true);
    }
  }
}
