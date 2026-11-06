import 'dart:ui';

import 'package:clippy_desktop/panel/clip_meta.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('friendlyApp names apps the way v0.4.2 did (P03-29)', () {
    expect(friendlyApp('google-chrome'), 'Chrome');
    expect(friendlyApp('com.mitchellh.ghostty'), 'Ghostty');
    expect(friendlyApp('org.gnome.Console'), 'Console');
    expect(friendlyApp('org.gnome.Ptyxis'), 'Ptyxis');
    expect(friendlyApp('my-cool_app'), 'My Cool App');
    expect(friendlyApp(null), isNull);
    expect(friendlyApp(''), isNull);
    final title = 'Inbox (3) — someone@example.com — Mozilla Thunderbird?';
    expect(friendlyApp(title.replaceAll('Thunderbird', 'Mail')), hasLength(28));
  });

  test('appMark gives the known colour and initial', () {
    final m = appMark('google-chrome')!;
    expect((m.name, m.initial, m.color), ('Chrome', 'C', const Color(0xFF3B6FD8)));
    expect(appMark('com.slack.Slack')!.color, const Color(0xFF5B2A5E));
    expect(appMark('org.gnome.Nautilus')!.name, 'Files');
  });

  test('an unknown app gets a stable hashed colour', () {
    final a = appMark('org.example.Thing')!, b = appMark('org.example.Thing')!, c = appMark('org.example.Other')!;
    expect(a.color, b.color);
    expect(a.color, isNot(c.color));
    expect(a.initial, 'T');
  });

  test('no app, no mark', () {
    expect(appMark(null), isNull);
    expect(appMark(''), isNull);
  });

  test('relativeTime reads like the designs (P02-20 ~)', () {
    final now = DateTime(2026, 11, 6, 1, 0);
    int ago(Duration d) => now.subtract(d).millisecondsSinceEpoch;
    expect(relativeTime(ago(const Duration(seconds: 20)), now), 'Just now');
    expect(relativeTime(ago(const Duration(minutes: 13)), now), '13 min ago');
    expect(relativeTime(ago(const Duration(minutes: 59)), now), '59 min ago');
    expect(relativeTime(DateTime(2026, 11, 5, 23, 0).millisecondsSinceEpoch, now), 'Yesterday');
    final noon = DateTime(2026, 11, 6, 15, 0);
    expect(relativeTime(DateTime(2026, 11, 6, 12, 0).millisecondsSinceEpoch, noon), '3 h ago');
    expect(relativeTime(DateTime(2026, 11, 1, 12, 0).millisecondsSinceEpoch, noon), 'Sun');
    expect(relativeTime(DateTime(2026, 10, 28, 12, 0).millisecondsSinceEpoch, noon), '28 Oct');
    expect(relativeTime(DateTime(2025, 10, 28, 12, 0).millisecondsSinceEpoch, noon), '28 Oct 2025');
  });

  test('codeLanguage guesses as v0.4.2 did (P03-28)', () {
    expect(codeLanguage('git status\ngit push'), 'bash');
    expect(codeLanguage('{"a": 1}'), 'json');
    expect(codeLanguage('SELECT * FROM clips'), 'sql');
    expect(codeLanguage('<div class="x"></div>'), 'html');
    expect(codeLanguage('fn main() { let mut x = 1; }'), 'rust');
    expect(codeLanguage('package main\nfunc main() {}'), 'go');
    expect(codeLanguage('def f(x):\n  return x'), 'py');
    expect(codeLanguage('interface A { b: string }'), 'ts');
    expect(codeLanguage('const a = () => 1;'), 'js');
    expect(codeLanguage('.a { color: red; }'), 'css');
    expect(codeLanguage('name: clippy\nversion: 1'), 'yaml');
    expect(codeLanguage('???'), isNull);
  });

  test('splitUrl gives the domain without www, and the rest', () {
    expect(splitUrl('https://www.vercel.com/blog/x?y=1'), (domain: 'vercel.com', path: '/blog/x?y=1'));
    expect(splitUrl('https://github.com'), (domain: 'github.com', path: ''));
    expect(splitUrl('not a url'), isNull);
  });

  test('fileLabel gives the size and the kind', () {
    expect(fileLabel(3565158, 'image/jpeg', 'IMG.jpg'), '3.4 MB · JPEG');
    expect(fileLabel(2048, 'application/x-debian-package', 'clippy_0.4.2_amd64.deb'), '2.0 KB · DEB');
    expect(fileLabel(900, 'application/octet-stream', 'blob'), '900 B · FILE');
  });

  test('inkOn picks black on light fills and white on dark ones', () {
    expect(inkOn(const Color(0xFFFFFFFF)), const Color(0xFF000000));
    expect(inkOn(const Color(0xFF000000)), const Color(0xFFFFFFFF));
    expect(inkOn(const Color(0xFFE95678)), const Color(0xFF000000)); // luminance ≈ 0.25
    expect(inkOn(const Color(0xFF5B2A5E)), const Color(0xFFFFFFFF));
  });

  test('extreme names and RTL text pass through (Review Focus 5)', () {
    expect(friendlyApp('x' * 10000), hasLength(10000)); // no spaces: one segment, title-cased
    expect(friendlyApp('שלום עולם'), 'שלום עולם');
    expect(appMark('ש')!.initial, 'ש');
  });

  // Re-graded from the final review: devtools prints rgb(NaN, NaN, NaN).
  test('parseCssColor turns away NaN and Infinity instead of throwing', () {
    expect(parseCssColor('rgb(NaN, NaN, NaN)'), isNull);
    expect(parseCssColor('hsl(Infinity, 50%, 50%)'), isNull);
    expect(parseCssColor('rgb(233 86 120)'), const Color(0xFFE95678));
  });
}
