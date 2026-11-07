import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/app/update_check.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  late ClippyDb db;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-update-');
    db = ClippyDb.open('${tmp.path}/c.db');
  });
  tearDown(() {
    db.close();
    tmp.deleteSync(recursive: true);
  });

  String release(String tag, List<String> assets) => jsonEncode({
        'tag_name': tag,
        'html_url': 'https://github.com/parth181195/clippy/releases/tag/$tag',
        'assets': [for (final a in assets) {'name': a}],
      });

  UpdateCheck make(FutureOr<({int status, String body})> Function(Uri) answer,
          {bool daily = false, int Function()? now, Map<String, String> env = const {}}) =>
      UpdateCheck(db: db, current: '0.5.0', daily: () => daily, env: env, get: (u) async => answer(u), nowMs: now);

  test("compareSemver as v0.4.2's", () {
    expect(compareSemver('0.10.0', '0.9.3'), 1);
    expect(compareSemver('0.5.0', '0.5.0-beta.1'), 1);
    expect(compareSemver('v0.5.0', '0.5.0'), 0);
    expect(compareSemver('0.4.2', '0.5.0'), -1);
  });

  test('newer only with a Linux build among the assets (§9, P14-05)', () async {
    var r = await make((_) => (status: 200, body: release('v0.6.0', ['clippy_0.6.0_amd64.deb', 'Clippy-0.6.0.exe']))).check();
    expect((r.ok, r.latest, r.newer, r.url), (true, '0.6.0', true, 'https://github.com/parth181195/clippy/releases/tag/v0.6.0'));
    r = await make((_) => (status: 200, body: release('v0.6.0', ['Clippy-0.6.0.exe', 'Clippy-0.6.0.dmg']))).check();
    expect((r.ok, r.newer), (true, false));
    r = await make((_) => (status: 200, body: release('v0.5.0', ['clippy_0.5.0_amd64.deb']))).check();
    expect(r.newer, false);
  });

  test('failures say why', () async {
    expect((await make((_) => (status: 403, body: '')).check()).error, 'GitHub answered 403');
    expect((await make((_) => throw const SocketException('down')).check()).error, 'Offline or blocked');
    expect((await make((_) => Completer<({int status, String body})>().future).check()).error, 'Timed out');
  });

  test("the result is cached in v0.4.2's update_info JSON and read back", () async {
    await make((_) => (status: 200, body: release('v0.6.0', ['a.deb'])), now: () => 1234).check();
    final row = jsonDecode(db.settingsRows()['update_info']!) as Map;
    expect(row, {'ok': true, 'current': '0.5.0', 'latest': '0.6.0', 'newer': true, 'url': 'https://github.com/parth181195/clippy/releases/tag/v0.6.0', 'checkedAt': 1234});
    final again = make((_) => throw StateError('no request'));
    expect((again.last?.latest, again.last?.checkedAt), ('0.6.0', 1234));
  });

  testWidgets('daily: 30 s after start when the last check is a day old, then every 6 h; off asks nothing', (t) async {
    var asked = 0, now = 10 * 24 * 3600 * 1000;
    var daily = true;
    final u = UpdateCheck(
        db: db,
        current: '0.5.0',
        daily: () => daily,
        env: const {},
        get: (_) async {
          asked++;
          return (status: 200, body: release('v0.5.0', ['a.deb']));
        },
        nowMs: () => now)
      ..start();
    await t.pump(const Duration(seconds: 29));
    expect(asked, 0);
    await t.pump(const Duration(seconds: 2));
    expect(asked, 1);
    now += 6 * 3600 * 1000;
    await t.pump(const Duration(hours: 6));
    expect(asked, 1); // checked 6 h ago: not over a day
    now += 19 * 3600 * 1000;
    await t.pump(const Duration(hours: 18));
    expect(asked, 2);
    daily = false;
    u.start();
    await t.pump(const Duration(days: 3));
    expect(asked, 2);
    u.dispose();
  });

  test('isolated: no request without CLIPPY_UPDATE_URL', () async {
    var asked = 0;
    final r = await make((_) {
      asked++;
      return (status: 200, body: '{}');
    }, env: const {'CLIPPY_ISOLATED': '1'}).check();
    expect((asked, r.ok, r.error), (0, false, 'Offline or blocked'));
  });
}
