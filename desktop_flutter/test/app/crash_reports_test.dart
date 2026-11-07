import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/app/crash_reports.dart';
import 'package:flutter_test/flutter_test.dart';

class _Boom implements Exception {
  _Boom(this.m);
  final String m;
  @override
  String toString() => m;
}

void main() {
  final posts = <(Uri, Map<String, String>, List<int>)>[];
  var on = true;
  setUp(() {
    posts.clear();
    on = true;
  });
  CrashReports make({Map<String, String> env = const {}}) => CrashReports(
      enabled: () => on,
      release: 'clippy@0.5.0',
      production: true,
      env: env,
      post: (u, h, b) async => posts.add((u, h, b)));
  Map<String, Object?> event(List<int> body) => jsonDecode(utf8.decode(body).split('\n')[2]) as Map<String, Object?>;

  test("v0.4.2's DSN: the envelope URL and key", () {
    final i = CrashReports.ingestFor(sentryDsn)!;
    expect(i.url.toString(), 'https://o4511466706567168.ingest.de.sentry.io/api/4511466713514064/envelope/');
    expect(i.key, 'f59125871e02e25184c68539abe30149');
  });

  test('an error posts one envelope: header, item, event with type, value, release and frames', () {
    final r = make();
    try {
      throw StateError('the database is closed');
    } catch (e, st) {
      r.report(e, st);
    }
    expect(posts, hasLength(1));
    final (url, headers, body) = posts.single;
    expect(url.host, 'o4511466706567168.ingest.de.sentry.io');
    expect(headers['x-sentry-auth'],
        'Sentry sentry_version=7, sentry_key=f59125871e02e25184c68539abe30149, sentry_client=clippy-flutter/0.5.0');
    final lines = utf8.decode(body).split('\n');
    expect(lines.length, 4); // three lines and the trailing newline
    expect((jsonDecode(lines[1]) as Map)['type'], 'event');
    final e = event(body);
    expect((e['release'], e['environment'], e['platform']), ('clippy@0.5.0', 'production', 'dart'));
    final ex = ((e['exception'] as Map)['values'] as List).single as Map;
    expect((ex['type'], ex['value']), ('StateError', 'Bad state: the database is closed'));
    final frames = (ex['stacktrace'] as Map)['frames'] as List;
    expect(frames, isNotEmpty);
    expect((frames.last as Map)['function'], contains('main')); // the throwing frame last
  });

  test('never what was copied: a second line, a token or a code is not sent (Review Focus 1)', () {
    expect(CrashReports.redact('FormatException: Unexpected character (at character 3)\nmy secret clip text'),
        'FormatException: Unexpected character (at character 3)');
    expect(CrashReports.redact("Bad value 'ghp_aB3dE5fG7hJ9kL1mN2pQ4rS6tU8vW0xY2zA4' for key"), 'Bad value [redacted] for key');
    expect(CrashReports.redact('code 492817 did not match'), 'code [redacted] did not match');
    expect(CrashReports.redact('x' * 300).length, 200);
    final r = make();
    r.report(_Boom('pasted: hunter2-Qz9!xLr8#vT4pW1m\nand the rest of the clip'), null);
    final v = (((event(posts.single.$3)['exception'] as Map)['values'] as List).single as Map)['value'] as String;
    expect(v, isNot(contains('hunter2')));
    expect(v, isNot(contains('rest of the clip')));
  });

  test('off sends nothing, and on again sends the next; one per type, 20 a launch', () {
    final r = make();
    on = false;
    r.report(StateError('a'), null);
    expect(posts, isEmpty);
    on = true;
    r.report(StateError('b'), null);
    r.report(StateError('c'), null); // the same type
    expect(posts, hasLength(1));
    for (var i = 0; i < 25; i++) {
      r.report(_Boom('$i'), null); // one type, still one
    }
    expect(posts, hasLength(2));
  });

  test('isolated: nothing without CLIPPY_SENTRY_URL; with it, a loopback server gets it', () async {
    make(env: const {'CLIPPY_ISOLATED': '1'}).report(StateError('x'), null);
    expect(posts, isEmpty);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final got = <String>[];
    server.listen((req) async {
      got.add(await utf8.decoder.bind(req).join());
      req.response.statusCode = 200;
      await req.response.close();
    });
    CrashReports(
        enabled: () => true,
        release: 'clippy@0.5.0',
        production: false,
        env: {'CLIPPY_ISOLATED': '1', 'CLIPPY_SENTRY_URL': 'http://127.0.0.1:${server.port}/api/1/envelope/'})
      .report(StateError('over loopback'), null);
    final end = DateTime.now().add(const Duration(seconds: 3));
    while (got.isEmpty && DateTime.now().isBefore(end)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    await server.close(force: true);
    expect(got.single, contains('over loopback'));
    expect(got.single, contains('"environment":"development"'));
  });

  test('redaction comes before the cut, splits on any space, and knows secrets in links (plan 7 final review)', () {
    final token = 'ghp_${'aB3dE5fG7hJ9kL1mN2pQ4rS6tU8vW0xY2zA4'}';
    expect(CrashReports.redact('${'x' * 195} $token'), isNot(contains('ghp_')));
    expect(CrashReports.redact('bad\t$token\tvalue'), 'bad\t[redacted]\tvalue');
    expect(CrashReports.redact('secret JBSWY3DPEHPK3PXP rejected'), 'secret [redacted] rejected');
    expect(CrashReports.redact('bad otpauth://totp/Acme:me?secret=JBSWY3DPEHPK3PXP&issuer=Acme here'), 'bad [redacted] here');
    expect(CrashReports.redact('GET https://x.io/a?token=abc123&b=1 failed'), 'GET https://x.io/a?token=[redacted]&b=1 failed');
    expect(CrashReports.redact('no file /home/me/.config/clippy/x', home: '/home/me'), 'no file ~/.config/clippy/x');
  });
}
