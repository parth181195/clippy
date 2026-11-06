import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// A link's page title and icon, fetched once with v0.4.2's safety rules
/// (P08-02–P08-07): a port of desktop/electron/link-preview.ts.

const _maxHtml = 512 * 1024;
const _maxIcon = 100 * 1024;
const _maxRedirects = 3;

typedef PreviewResult = ({String status, String? title, String? description, Uint8List? icon});
typedef Resolve = Future<List<InternetAddress>> Function(String host);

/// Loopback, private, link-local, CGNAT, multicast and unspecified addresses.
bool isPrivateAddress(InternetAddress a) {
  final b = a.rawAddress;
  if (a.type == InternetAddressType.IPv4) return _privateV4(b[0], b[1]);
  if (b.length != 16) return true;
  final allZero = b.sublist(0, 15).every((x) => x == 0);
  if (allZero && (b[15] == 0 || b[15] == 1)) return true; // :: and ::1
  final mapped = b.sublist(0, 10).every((x) => x == 0) && b[10] == 0xff && b[11] == 0xff;
  if (mapped) return _privateV4(b[12], b[13]);
  return b[0] == 0xfc || b[0] == 0xfd || (b[0] == 0xfe && (b[1] & 0xc0) == 0x80) || b[0] == 0xff;
}

bool _privateV4(int a, int b) =>
    a == 0 ||
    a == 10 ||
    a == 127 ||
    a >= 224 ||
    (a == 100 && b >= 64 && b <= 127) ||
    (a == 169 && b == 254) ||
    (a == 172 && b >= 16 && b <= 31) ||
    (a == 192 && b == 168);

class _Blocked implements Exception {}

/// Refuses other schemes, localhost and `.local`, and hosts that resolve to
/// any private address — checked again at every redirect.
Future<void> _assertPublic(Uri u, Resolve resolve) async {
  if (u.scheme != 'http' && u.scheme != 'https') throw _Blocked();
  final host = u.host.toLowerCase();
  if (host.isEmpty || host == 'localhost' || host.endsWith('.localhost') || host.endsWith('.local')) throw _Blocked();
  final literal = InternetAddress.tryParse(host);
  final addrs = literal != null ? [literal] : await resolve(host);
  if (addrs.isEmpty || addrs.any(isPrivateAddress)) throw _Blocked();
}

/// Up to [cap] bytes of a body (more only to tell that it went over).
Future<Uint8List> _read(HttpClientResponse res, int cap) async {
  final out = BytesBuilder(copy: false);
  final done = Completer<void>();
  late final StreamSubscription<List<int>> sub;
  sub = res.listen(
    (chunk) {
      out.add(chunk);
      if (out.length > cap && !done.isCompleted) {
        unawaited(sub.cancel());
        done.complete();
      }
    },
    onError: (Object e) {
      if (!done.isCompleted) done.completeError(e);
    },
    onDone: () {
      if (!done.isCompleted) done.complete();
    },
    cancelOnError: true,
  );
  await done.future;
  return out.takeBytes();
}

typedef _Page = ({Uri url, Uint8List body, String type});

/// A GET with per-hop checks and at most [_maxRedirects] redirects.
Future<_Page> _fetchCapped(HttpClient client, Uri start, int cap, Resolve resolve) async {
  var url = start;
  for (var hop = 0; hop <= _maxRedirects; hop++) {
    await _assertPublic(url, resolve);
    final req = await client.getUrl(url);
    req.followRedirects = false;
    req.headers
      ..set(HttpHeaders.userAgentHeader, 'Clippy link preview')
      ..set(HttpHeaders.acceptHeader, 'text/html,image/*;q=0.9,*/*;q=0.5');
    final res = await req.close();
    final location = res.headers.value(HttpHeaders.locationHeader);
    if (res.statusCode >= 300 && res.statusCode < 400 && location != null) {
      await res.drain<void>().catchError((_) {});
      url = url.resolve(location);
      continue;
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      await res.drain<void>().catchError((_) {});
      throw HttpException('HTTP ${res.statusCode}', uri: url);
    }
    return (url: url, body: await _read(res, cap), type: res.headers.value(HttpHeaders.contentTypeHeader) ?? '');
  }
  throw HttpException('too many redirects', uri: url);
}

String _decodeEntities(String s) => s.replaceAllMapped(RegExp(r'&(#x?[0-9a-f]+|amp|lt|gt|quot|apos|#39);', caseSensitive: false), (m) {
      final k = m[1]!.toLowerCase();
      switch (k) {
        case 'amp':
          return '&';
        case 'lt':
          return '<';
        case 'gt':
          return '>';
        case 'quot':
          return '"';
        case 'apos' || '#39':
          return "'";
      }
      final n = k.startsWith('#x') ? int.tryParse(k.substring(2), radix: 16) : int.tryParse(k.substring(1));
      return n != null && n <= 0x10ffff ? String.fromCharCode(n) : m[0]!;
    });

String? _clean(String? s, int max) {
  if (s == null) return null;
  final v = _decodeEntities(s).replaceAll(RegExp(r'\s+'), ' ').trim();
  if (v.isEmpty) return null;
  return v.length > max ? v.substring(0, max) : v;
}

/// og:title, else `<title>`; og:description, else description; and the best
/// icon href (apple-touch or PNG preferred), as v0.4.2's parseHtmlMeta.
({String? title, String? description, String? iconHref}) parseHtmlMeta(String html) {
  final head = html.length > _maxHtml ? html.substring(0, _maxHtml) : html;
  final metas = RegExp(r'<meta\b[^>]*>', caseSensitive: false).allMatches(head).map((m) => m[0]!).toList();
  String? meta(String prop) {
    for (final tag in metas) {
      final key = RegExp(r'''(?:property|name)\s*=\s*["']([^"']+)["']''', caseSensitive: false).firstMatch(tag)?[1];
      if (key?.toLowerCase() == prop) {
        return RegExp(r'''content\s*=\s*["']([^"']*)["']''', caseSensitive: false).firstMatch(tag)?[1];
      }
    }
    return null;
  }

  final rawTitle =
      meta('og:title') ?? RegExp(r'<title[^>]*>([\s\S]*?)</title>', caseSensitive: false).firstMatch(head)?[1];
  final rawDesc = meta('og:description') ?? meta('description');
  String? icon;
  for (final m in RegExp(r'<link\b[^>]*>', caseSensitive: false).allMatches(head)) {
    final tag = m[0]!;
    final rel = RegExp(r'''rel\s*=\s*["']([^"']+)["']''', caseSensitive: false).firstMatch(tag)?[1]?.toLowerCase() ?? '';
    final href = RegExp(r'''href\s*=\s*["']([^"']+)["']''', caseSensitive: false).firstMatch(tag)?[1];
    if (href == null || !rel.split(RegExp(r'\s+')).any((r) => r == 'icon' || r == 'apple-touch-icon')) continue;
    if (icon == null || rel.contains('apple-touch-icon') || RegExp(r'\.png(\?|$)', caseSensitive: false).hasMatch(href)) {
      icon = href;
    }
  }
  return (title: _clean(rawTitle, 300), description: _clean(rawDesc, 500), iconHref: icon);
}

/// Fetches [u]'s title and icon within [timeout] in all. The status is `ok`,
/// `timeout`, `error` or `blocked`.
Future<PreviewResult> fetchPreview(Uri u,
    {Resolve? resolve, HttpClient? client, Duration timeout = const Duration(seconds: 3)}) async {
  final http = client ?? HttpClient();
  final look = resolve ?? InternetAddress.lookup;
  String? title, description;
  Uint8List? icon;
  try {
    await () async {
      final page = await _fetchCapped(http, u, _maxHtml, look);
      if (!page.type.toLowerCase().contains('html')) return;
      final body = page.body.length > _maxHtml ? page.body.sublist(0, _maxHtml) : page.body;
      final m = parseHtmlMeta(utf8.decode(body, allowMalformed: true));
      title = m.title;
      description = m.description;
      try {
        final ic = await _fetchCapped(http, page.url.resolve(m.iconHref ?? '/favicon.ico'), _maxIcon, look);
        if (ic.type.toLowerCase().startsWith('image/') && ic.body.isNotEmpty && ic.body.length <= _maxIcon) {
          icon = ic.body;
        }
      } on Object {
        // no icon
      }
    }()
        .timeout(timeout);
    return (status: 'ok', title: title, description: description, icon: icon);
  } on _Blocked {
    return (status: 'blocked', title: null, description: null, icon: null);
  } on TimeoutException {
    return (status: 'timeout', title: null, description: null, icon: null);
  } on Object {
    return (status: 'error', title: null, description: null, icon: null);
  } finally {
    http.close(force: true);
  }
}
