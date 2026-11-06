import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:clippy_desktop/links/link_preview.dart';
import 'package:flutter_test/flutter_test.dart';

/// Pages on a local server, reached as public-looking hosts: the resolver
/// says they're public, and the client's connections go to the server.
void main() {
  late HttpServer server;
  late Map<String, Future<void> Function(HttpRequest r)> pages;
  final public = [InternetAddress('93.184.216.34')];

  setUp(() async {
    pages = {};
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) async {
      final page = pages['${r.headers.host}${r.uri.path}'];
      if (page == null) {
        r.response.statusCode = 404;
      } else {
        await page(r);
      }
      await r.response.close();
    });
  });
  tearDown(() => server.close(force: true));

  final connectedTo = <String>[];
  Future<PreviewResult> fetch(String url,
          {Duration timeout = const Duration(seconds: 3), Resolve? resolve}) =>
      fetchPreview(Uri.parse(url),
          resolve: resolve ?? (host) async => host.endsWith('.test') ? public : [InternetAddress(host)],
          // Every connection goes to the address that passed the check; the
          // test then reaches its local server in its place.
          connect: (address, uri) {
            connectedTo.add(address.address);
            return Socket.startConnect(InternetAddress.loopbackIPv4, server.port);
          },
          timeout: timeout);

  void html(String host, String path, String body, {String type = 'text/html; charset=utf-8'}) => pages['$host$path'] = (r) async {
        r.response.headers.set('content-type', type);
        r.response.write(body);
      };
  void bytes(String host, String path, List<int> body, String type) => pages['$host$path'] = (r) async {
        r.response.headers.set('content-type', type);
        r.response.add(body);
      };

  group('isPrivateAddress (P08-04)', () {
    test('private, loopback, link-local, CGNAT, multicast and unspecified', () {
      for (final a in ['0.0.0.0', '10.1.2.3', '127.0.0.1', '100.64.0.1', '100.127.255.255', '169.254.1.1', '172.16.0.1',
        '172.31.255.255', '192.168.1.1', '224.0.0.1', '255.255.255.255', '::', '::1', 'fc00::1', 'fd12::1', 'fe80::1',
        'ff02::1', '::ffff:10.0.0.1', '::ffff:127.0.0.1', '::10.0.0.1', '64:ff9b::a00:1', '::ffff:0:10.0.0.1', 'fec0::1']) {
        expect(isPrivateAddress(InternetAddress(a)), true, reason: a);
      }
    });
    test('public', () {
      for (final a in ['93.184.216.34', '1.1.1.1', '100.63.0.1', '172.32.0.1', '2606:4700::1111', '::ffff:93.184.216.34']) {
        expect(isPrivateAddress(InternetAddress(a)), false, reason: a);
      }
    });
  });

  test('og:title beats <title>; entities, whitespace and 300 characters (P08-05)', () async {
    html('a.test', '/', '<html><head><title>Plain</title>'
        '<meta property="og:title" content="  Fish &amp; Chips &#39;n&#x27;  more  "></head></html>');
    final r = await fetch('http://a.test/');
    expect((r.status, r.title), ('ok', "Fish & Chips 'n' more"));
    html('b.test', '/', '<title>${'x' * 400}</title>');
    expect((await fetch('http://b.test/')).title?.length, 300);
  });

  test('the icon: apple-touch or png preferred, image/* only, else /favicon.ico (P08-06)', () async {
    html('a.test', '/', '<link rel="icon" href="/i.svg"><link rel="apple-touch-icon" href="/touch.png">');
    bytes('a.test', '/touch.png', [1, 2, 3], 'image/png');
    expect((await fetch('http://a.test/')).icon, Uint8List.fromList([1, 2, 3]));
    html('b.test', '/', '<title>t</title>');
    bytes('b.test', '/favicon.ico', [9], 'image/x-icon');
    expect((await fetch('http://b.test/')).icon, Uint8List.fromList([9]));
    html('c.test', '/', '<title>t</title>');
    html('c.test', '/favicon.ico', 'not an image');
    expect((await fetch('http://c.test/')).icon, isNull);
  });

  test('an icon over 100 KB is dropped, not kept truncated', () async {
    html('a.test', '/', '<title>t</title>');
    bytes('a.test', '/favicon.ico', List.filled(101 * 1024, 7), 'image/x-icon');
    final r = await fetch('http://a.test/');
    expect((r.status, r.icon), ('ok', null));
  });

  test('blocked: other schemes, localhost, .local, private hosts, and a redirect to one (P08-04)', () async {
    for (final u in ['ftp://a.test/', 'javascript:alert(1)', 'http://localhost/', 'http://printer.local/',
      'http://127.0.0.1/', 'http://[::ffff:10.0.0.1]/']) {
      expect((await fetch(u)).status, 'blocked', reason: u);
    }
    pages['a.test/'] = (r) async {
      r.response.statusCode = 302;
      r.response.headers.set('location', 'http://127.0.0.1/admin');
    };
    expect((await fetch('http://a.test/')).status, 'blocked');
  });

  test('three redirects are followed; a fourth is an error', () async {
    for (var i = 0; i < 4; i++) {
      pages['a.test/$i'] = (r) async {
        r.response.statusCode = 301;
        r.response.headers.set('location', '/${i + 1}');
      };
    }
    html('a.test', '/4', '<title>end</title>');
    expect((await fetch('http://a.test/1')).title, 'end');
    expect((await fetch('http://a.test/0')).status, 'error');
  });

  test('a slow server times out; a huge page is cut at 512 KB; non-HTML is ok without a title', () async {
    pages['a.test/'] = (r) async => Future<void>.delayed(const Duration(seconds: 2));
    expect((await fetch('http://a.test/', timeout: const Duration(milliseconds: 200))).status, 'timeout');
    html('b.test', '/', '${' ' * (600 * 1024)}<title>too far</title>');
    final big = await fetch('http://b.test/');
    expect((big.status, big.title), ('ok', null));
    bytes('c.test', '/', [0xff, 0xfe, 0x00], 'application/octet-stream');
    final bin = await fetch('http://c.test/');
    expect((bin.status, bin.title), ('ok', null));
  });

  test('invalid UTF-8 and a 500 are no crash', () async {
    bytes('a.test', '/', [...utf8.encode('<title>caf'), 0xff, ...utf8.encode('é</title>')], 'text/html');
    expect((await fetch('http://a.test/')).status, 'ok');
    pages['b.test/'] = (r) async => r.response.statusCode = 500;
    expect((await fetch('http://b.test/')).status, 'error');
  });

  // Final review (M3): v0.4.2's regexes took ~40 s on such a page.
  test('a page built to stall the parser is read in well under the deadline', () async {
    for (final (host, junk) in [('a.test', '<meta '), ('b.test', '<link '), ('c.test', '<title>')]) {
      html(host, '/', junk * (500 * 1024 ~/ junk.length));
      final watch = Stopwatch()..start();
      final r = await fetch('http://$host/');
      expect(r.status, 'ok', reason: host);
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)), reason: host);
    }
  });

  test('a slow icon keeps the title (v0.4.2 did)', () async {
    html('a.test', '/', '<title>Kept</title>');
    pages['a.test/favicon.ico'] = (r) async => Future<void>.delayed(const Duration(seconds: 2));
    final r = await fetch('http://a.test/', timeout: const Duration(milliseconds: 600));
    expect((r.status, r.title, r.icon), ('ok', 'Kept', null));
  });

  test('DNS rebinding: the connection goes to the address that was checked', () async {
    html('a.test', '/', '<title>t</title>');
    var lookups = 0;
    connectedTo.clear();
    final r = await fetch('http://a.test/', resolve: (host) async {
      lookups++;
      return lookups == 1 ? public : [InternetAddress.loopbackIPv4];
    });
    expect(r.status, 'ok');
    expect(connectedTo.toSet(), {'93.184.216.34'});
  });
}
