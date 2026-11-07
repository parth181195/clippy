import 'dart:io';
import 'dart:typed_data';

import 'package:clippy_desktop/codes/codes_service.dart';
import 'package:clippy_desktop/codes/otp.dart';
import 'package:clippy_desktop/codes/safe_storage.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/data/settings.dart';
import 'package:flutter_test/flutter_test.dart';

const secret = 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ'; // "12345678901234567890"

void main() {
  late Directory tmp;
  late ClippyDb db;
  late CodesService codes;
  late List<String> clipboard;
  var settings = const Settings();
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-codes-');
    db = ClippyDb.open('${tmp.path}/c.db');
    clipboard = [];
    settings = const Settings();
    codes = CodesService(
      db: db,
      storage: SafeStorage.withPassword('testpassword'),
      settings: () => settings,
      writeText: (t) async => clipboard.add(t),
      readText: () async => clipboard.isEmpty ? null : clipboard.last,
    );
  });
  tearDown(() {
    codes.dispose();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  CodeInput input(String issuer, {String account = 'me', OtpKind kind = OtpKind.totp, String s = secret, int digits = 6}) =>
      CodeInput(issuer: issuer, account: account, secret: s, kind: kind, algorithm: OtpAlgorithm.sha1, digits: digits, period: 30);

  test('pinned first, then position, then issuer A–Z; a secret never leaves as text', () {
    final b = codes.add(input('beta')).id!;
    codes.add(input('Alpha', s: 'JBSWY3DPEHPK3PXP'));
    final c = codes.add(input('gamma', s: 'MZXW6YTBOI')).id!;
    codes.setPinned(c, true);
    expect(codes.list().map((e) => e.issuer), ['gamma', 'beta', 'Alpha']);
    codes.reorder([c, codes.list()[2].id, b]);
    expect(codes.list().map((e) => e.issuer), ['gamma', 'Alpha', 'beta']);
    final row = db.otpRow(b)!;
    expect(row['secret_enc'], isA<Uint8List>());
    expect(String.fromCharCodes((row['secret_enc'] as Uint8List).take(3)), 'v11');
  });

  test("now: the code, the next one in the last 5 s, and seconds left (P09-03, P09-05)", () {
    final id = codes.add(input('Acme', digits: 8)).id!;
    final at59 = codes.now(59000).single;
    expect((at59.id, at59.code, at59.remaining), (id, '94287082', 1));
    expect(at59.next, isNotNull);
    expect(codes.now(30000).single.next, isNull); // 30 s left: not yet
    settings = const Settings(codesShowNext: false);
    expect(codes.now(59000).single.next, isNull);
  });

  test('duplicates are refused; no keyring refuses too (P09-22, P09-24)', () {
    expect(codes.add(input('Acme', account: 'Me')).error, isNull);
    expect(codes.add(input('acme ', account: 'me')).error, 'This code is already in Clippy.');
    // No issuer: stored under its account, and found again (plan 4's carried minor).
    expect(codes.add(input('', account: 'solo@x.io')).error, isNull);
    expect(codes.add(input('', account: 'solo@x.io')).error, 'This code is already in Clippy.');
    expect(codes.add(input('', account: 'solo@x.io', s: 'JBSWY3DPEHPK3PXQ')).error, isNull); // another secret
    final none = CodesService(db: db, storage: SafeStorage.none(), settings: () => settings,
        writeText: (_) async {}, readText: () async => null);
    expect(none.add(input('Other')).error, 'No system keyring — codes can’t be stored.');
    none.dispose();
  });

  test('an undecryptable secret says "Needs re-import" (P09-25 ~)', () {
    final id = codes.add(input('Acme')).id!;
    final other = CodesService(db: db, storage: SafeStorage.withPassword('another'), settings: () => settings,
        writeText: (_) async {}, readText: () async => null);
    final n = other.now(0).single;
    expect((n.id, n.code, n.broken), (id, null, true));
    other.dispose();
  });

  test('HOTP: Next advances the counter (P09-12); using a code stamps last_used_at (P09-40)', () {
    final id = codes.add(input('Acme', kind: OtpKind.hotp)).id!;
    expect(codes.now(0).single.code, '755224');
    expect(codes.hotpNext(id), '287082');
    expect(codes.list().single.counter, 1);
    expect(codes.codeFor(id, 0), '287082');
    expect(db.otpRow(id)!['last_used_at'], isNotNull);
  });

  testWidgets('paste and copy clear the clipboard after 30 s, only if it still holds the code (P09-06–P09-09)',
      (t) async {
    final id = codes.add(input('Acme')).id!;
    await codes.copy(id, nowMs: 0);
    expect(clipboard.single, '755224');
    expect(codes.clearsIn!.inMilliseconds, inInclusiveRange(29000, 30000));
    await t.pump(const Duration(seconds: 30));
    await t.pump();
    expect(clipboard.last, '');
    await codes.copy(id, nowMs: 0);
    clipboard.add('something else');
    await t.pump(const Duration(seconds: 30));
    await t.pump();
    expect(clipboard.last, 'something else');
    settings = const Settings(codesClearClipboard: false);
    await codes.copy(id, nowMs: 0);
    expect(codes.clearsIn, isNull);
  });

  test('rename, pin and delete', () {
    final id = codes.add(input('Acme')).id!;
    codes.rename(id, '  ');
    expect(codes.list().single.issuer, 'Unnamed');
    codes.rename(id, 'Proton');
    codes.setPinned(id, true);
    expect((codes.list().single.issuer, codes.list().single.pinned), ('Proton', true));
    codes.delete(id);
    expect(codes.list(), isEmpty);
  });
}
