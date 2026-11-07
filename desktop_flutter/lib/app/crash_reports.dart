import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../capture/secret.dart' show looksSecret;
import 'mem.dart' show logLine;

/// v0.4.2's DSN (P14-06): a write-only ingest key, safe to embed.
const sentryDsn = 'https://f59125871e02e25184c68539abe30149@o4511466706567168.ingest.de.sentry.io/4511466713514064';

typedef CrashPost = Future<void> Function(Uri url, Map<String, String> headers, List<int> body);

/// Crash reports to Sentry (P14-06, plan 7 Call 1): Dart errors only, as an
/// envelope over one POST each, on by default and read live from settings.
/// The message is its first line, cut and redacted: never clip content, a
/// code or a token (Review Focus 1). At most one report per error type and
/// 20 a launch. Isolated runs send nothing unless CLIPPY_SENTRY_URL says where.
class CrashReports {
  CrashReports({
    required this.enabled,
    required this.release,
    required this.production,
    String dsn = sentryDsn,
    Map<String, String>? env,
    CrashPost? post,
    DateTime Function()? now,
  })  : _post = post ?? _httpPost,
        _now = now ?? DateTime.now {
    final e = env ?? Platform.environment;
    final parsed = ingestFor(dsn);
    _auth = parsed?.key;
    final override = e['CLIPPY_SENTRY_URL'];
    if (override != null) {
      _url = Uri.parse(override);
    } else if (e['CLIPPY_ISOLATED'] == '1') {
      _url = null; // no network from test runs
    } else {
      _url = parsed?.url;
    }
  }

  final bool Function() enabled;
  final String release;
  final bool production;
  final CrashPost _post;
  final DateTime Function() _now;
  Uri? _url;
  String? _auth;
  final _seen = <String>{};
  int _sent = 0;
  static const maxPerLaunch = 20;
  final _rnd = Random.secure();

  /// The DSN's envelope endpoint and key.
  static ({Uri url, String key})? ingestFor(String dsn) {
    final d = Uri.tryParse(dsn);
    if (d == null || d.userInfo.isEmpty || d.pathSegments.isEmpty) return null;
    return (url: Uri(scheme: d.scheme, host: d.host, port: d.hasPort ? d.port : null, path: '/api/${d.pathSegments.last}/envelope/'),
        key: d.userInfo);
  }

  static final _digits = RegExp(r'(?<![\w.])\d{6,8}(?![\w.])');
  static final _otpauth = RegExp(r'otpauth://\S*', caseSensitive: false);
  static final _queryValue = RegExp(r'((?:secret|token|key|password|code)=)[^&\s]+', caseSensitive: false);
  // A base32 secret (an authenticator's): only capitals and 2–7, 16 or more.
  static final _base32 = RegExp(r'(?<![A-Za-z0-9])[A-Z2-7]{16,}=*(?![A-Za-z0-9])');

  /// The first line with anything secret-looking replaced (a token, a 6–8
  /// digit code, a base32 secret, an otpauth link, a secret in a query), the
  /// home folder as ~, then at most 200 characters: redacted first, so no
  /// token's start survives the cut (plan 7 final review).
  static String redact(String message, {String? home}) {
    var first = message.split('\n').first;
    first = first.replaceAll(_otpauth, '[redacted]').replaceAllMapped(_queryValue, (m) => '${m[1]}[redacted]');
    first = first.replaceAll(_base32, '[redacted]').replaceAll(_digits, '[redacted]');
    first = first.splitMapJoin(RegExp(r'\s+'),
        onNonMatch: (w) => looksSecret(w.replaceAll(RegExp(r'''^["'(\[]+|["')\],.:;]+$'''), '')) ? '[redacted]' : w);
    final h = home ?? Platform.environment['HOME'];
    if (h != null && h.length > 1) first = first.replaceAll(h, '~');
    return first.length > 200 ? first.substring(0, 200) : first;
  }

  static final _frame = RegExp(r'^#\d+\s+(.+?) \((.+?)(?::(\d+))?(?::(\d+))?\)$');

  /// Dart's trace as Sentry frames, oldest first; home folders become ~.
  static List<Map<String, Object?>> frames(StackTrace? stack) {
    if (stack == null) return const [];
    final home = Platform.environment['HOME'];
    final out = <Map<String, Object?>>[];
    for (final line in stack.toString().split('\n')) {
      final m = _frame.firstMatch(line.trim());
      if (m == null) continue;
      var file = m[2]!;
      if (home != null && home.length > 1) file = file.replaceAll(home, '~');
      out.add({
        'function': m[1],
        'filename': file,
        'lineno': ?int.tryParse(m[3] ?? ''),
        'colno': ?int.tryParse(m[4] ?? ''),
        'in_app': file.startsWith('package:clippy_desktop/'),
      });
    }
    return out.reversed.toList();
  }

  /// The envelope for one error.
  List<int> envelope(Object error, StackTrace? stack) {
    final id = [for (var i = 0; i < 16; i++) _rnd.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
    final at = _now().toUtc().toIso8601String();
    final event = {
      'event_id': id,
      'timestamp': at,
      'platform': 'dart',
      'level': 'error',
      'release': release,
      'environment': production ? 'production' : 'development',
      'contexts': {
        'os': {'name': 'Linux'},
      },
      'sdk': {'name': 'clippy.flutter', 'version': release.split('@').last},
      'exception': {
        'values': [
          {
            'type': error.runtimeType.toString(),
            'value': redact(error.toString()),
            'stacktrace': {'frames': frames(stack)},
          },
        ],
      },
    };
    return utf8.encode('${jsonEncode({'event_id': id, 'sent_at': at})}\n'
        '${jsonEncode({'type': 'event', 'content_type': 'application/json'})}\n'
        '${jsonEncode(event)}\n');
  }

  void report(Object error, StackTrace? stack) {
    final url = _url;
    if (url == null || !enabled() || _sent >= maxPerLaunch) return;
    if (!_seen.add(error.runtimeType.toString())) return;
    _sent++;
    final headers = {
      'content-type': 'application/x-sentry-envelope',
      'x-sentry-auth': 'Sentry sentry_version=7, sentry_key=$_auth, sentry_client=clippy-flutter/${release.split('@').last}',
    };
    unawaited(_post(url, headers, envelope(error, stack)).catchError((Object e) {
      logLine('crash report not sent: ${e.runtimeType}');
    }));
  }

  /// One POST, 5 s at most in all: the timeout is inside, so the client
  /// is closed even when a server accepts and stalls (plan 7 final review).
  static Future<void> _httpPost(Uri url, Map<String, String> headers, List<int> body) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      await () async {
        final req = await client.postUrl(url);
        headers.forEach(req.headers.set);
        req.add(body);
        final res = await req.close();
        await res.drain<void>();
      }()
          .timeout(const Duration(seconds: 5));
    } finally {
      client.close(force: true);
    }
  }
}
