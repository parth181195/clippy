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
  bool zeros(int from, int to) => b.sublist(from, to).every((x) => x == 0);
  // IPv4 inside IPv6: mapped (::ffff:a.b.c.d), compatible (::a.b.c.d),
  // SIIT (::ffff:0:a.b.c.d) and NAT64 (64:ff9b::/96).
  final mapped = zeros(0, 10) && b[10] == 0xff && b[11] == 0xff;
  final compatible = zeros(0, 12);
  final siit = zeros(0, 8) && b[8] == 0xff && b[9] == 0xff && b[10] == 0 && b[11] == 0;
  final nat64 = b[0] == 0 && b[1] == 0x64 && b[2] == 0xff && b[3] == 0x9b && zeros(4, 12);
  if (mapped || compatible || siit || nat64) return _privateV4(b[12], b[13]);
  return b[0] == 0xfc ||
      b[0] == 0xfd ||
      (b[0] == 0xfe && (b[1] & 0xc0) == 0x80) || // link-local
      (b[0] == 0xfe && (b[1] & 0xc0) == 0xc0) || // site-local
      b[0] == 0xff;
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
/// any private address — checked again at every redirect. Returns the
/// address to connect to: the one checked, so a second lookup can't swap in
/// a private one (DNS rebinding).
Future<InternetAddress> _assertPublic(Uri u, Resolve resolve) async {
  if (u.scheme != 'http' && u.scheme != 'https') throw _Blocked();
  final host = u.host.toLowerCase();
  if (host.isEmpty || host == 'localhost' || host.endsWith('.localhost') || host.endsWith('.local')) throw _Blocked();
  final literal = InternetAddress.tryParse(host);
  final addrs = literal != null ? [literal] : await resolve(host);
  if (addrs.isEmpty || addrs.any(isPrivateAddress)) throw _Blocked();
  return addrs.first;
}

typedef Connect = Future<ConnectionTask<Socket>> Function(InternetAddress address, Uri uri);

/// Connects to [address] for [uri]'s host: TLS checks the certificate
/// against the host name a lookup carries.
Future<ConnectionTask<Socket>> _connect(InternetAddress address, Uri uri) => uri.scheme == 'https'
    ? SecureSocket.startConnect(address, uri.port)
    : Socket.startConnect(address, uri.port);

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

/// A GET with per-hop checks and at most [_maxRedirects] redirects; each
/// hop connects to the address its check passed ([pinned]).
Future<_Page> _fetchCapped(
    HttpClient client, Uri start, int cap, Resolve resolve, Map<String, InternetAddress> pinned) async {
  var url = start;
  for (var hop = 0; hop <= _maxRedirects; hop++) {
    pinned[url.host.toLowerCase()] = await _assertPublic(url, resolve);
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

/// Each `<name …>` tag in [head], found with indexOf: linear, whatever the
/// page holds (a regex over a crafted page took tens of seconds).
Iterable<String> _tags(String head, String lower, String name) sync* {
  final open = '<$name';
  var at = 0;
  while (true) {
    final i = lower.indexOf(open, at);
    if (i < 0) return;
    final after = i + open.length;
    if (after < lower.length && !RegExp(r'[\s/>]').hasMatch(lower[after])) {
      at = after;
      continue;
    }
    final close = lower.indexOf('>', after);
    if (close < 0) return; // an unclosed tag: nothing more to read
    yield head.substring(i, close + 1);
    at = close + 1;
  }
}

String? _attr(String tag, String name) =>
    RegExp('$name\\s*=\\s*["\']([^"\']*)["\']', caseSensitive: false).firstMatch(tag)?[1];

/// og:title, else `<title>`; og:description, else description; and the best
/// icon href (apple-touch or PNG preferred), as v0.4.2's parseHtmlMeta. Only
/// the head is read: up to `</head>`, at most 64 KB.
({String? title, String? description, String? iconHref}) parseHtmlMeta(String html) {
  var head = html.length > 64 * 1024 ? html.substring(0, 64 * 1024) : html;
  var lower = head.toLowerCase();
  final end = lower.indexOf('</head>');
  if (end >= 0) {
    head = head.substring(0, end);
    lower = lower.substring(0, end);
  }
  String? meta(String prop) {
    for (final tag in _tags(head, lower, 'meta')) {
      if ((_attr(tag, 'property') ?? _attr(tag, 'name'))?.toLowerCase() == prop) return _attr(tag, 'content');
    }
    return null;
  }

  String? title = meta('og:title');
  if (title == null) {
    final t = lower.indexOf('<title');
    final open = t < 0 ? -1 : lower.indexOf('>', t);
    final close = open < 0 ? -1 : lower.indexOf('</title>', open);
    if (close > open && open >= 0) title = head.substring(open + 1, close);
  }
  final rawDesc = meta('og:description') ?? meta('description');
  String? icon;
  for (final tag in _tags(head, lower, 'link')) {
    final rel = _attr(tag, 'rel')?.toLowerCase() ?? '';
    final href = _attr(tag, 'href');
    if (href == null || !rel.split(RegExp(r'\s+')).any((r) => r == 'icon' || r == 'apple-touch-icon')) continue;
    if (icon == null || rel.contains('apple-touch-icon') || RegExp(r'\.png(\?|$)', caseSensitive: false).hasMatch(href)) {
      icon = href;
    }
  }
  return (title: _clean(title, 300), description: _clean(rawDesc, 500), iconHref: icon);
}

/// Fetches [u]'s title and icon within [timeout] in all. The status is `ok`,
/// `timeout`, `error` or `blocked`. A page that was read is `ok` even if its
/// icon is slow or missing (v0.4.2 kept the title then too).
Future<PreviewResult> fetchPreview(Uri u,
    {Resolve? resolve, Connect? connect, Duration timeout = const Duration(seconds: 3)}) async {
  final look = resolve ?? InternetAddress.lookup;
  final dial = connect ?? _connect;
  final pinned = <String, InternetAddress>{};
  final http = HttpClient()
    ..findProxy = ((_) => 'DIRECT')
    ..connectionFactory = (uri, _, _) {
      final address = pinned[uri.host.toLowerCase()];
      if (address == null) throw _Blocked();
      return dial(address, uri);
    };
  final watch = Stopwatch()..start();
  try {
    final page = await _fetchCapped(http, u, _maxHtml, look, pinned).timeout(timeout);
    if (!page.type.toLowerCase().contains('html')) return (status: 'ok', title: null, description: null, icon: null);
    final body = page.body.length > _maxHtml ? page.body.sublist(0, _maxHtml) : page.body;
    final m = parseHtmlMeta(utf8.decode(body, allowMalformed: true));
    Uint8List? icon;
    final left = timeout - watch.elapsed;
    if (left > Duration.zero) {
      try {
        final ic = await _fetchCapped(http, page.url.resolve(m.iconHref ?? '/favicon.ico'), _maxIcon, look, pinned)
            .timeout(left);
        if (ic.type.toLowerCase().startsWith('image/') && ic.body.isNotEmpty && ic.body.length <= _maxIcon) icon = ic.body;
      } on Object {
        // no icon; the title stands
      }
    }
    return (status: 'ok', title: m.title, description: m.description, icon: icon);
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
