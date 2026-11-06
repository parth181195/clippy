import 'package:clippy_desktop/shell/focused_app.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  FocusedApp make() => FocusedApp(fallback: () => 'xdotool-app');

  test('xdotool decides only until the shell has reported once', () {
    expect(make().current(), 'xdotool-app');
  });

  // The extension reports only on focus changes, so its last report stays
  // true until the next one: an excluded authenticator looked at for 6 s
  // must still be excluded (final review, Important 6; v0.4.2 expired it).
  test("the shell's last report holds until the next one", () {
    final f = make()..pushFromShell('com.belmoussaoui.Authenticator');
    // However long ago that was, it holds until the next report.
    expect(f.current(), 'com.belmoussaoui.Authenticator');
    f.pushFromShell('kitty');
    expect(f.current(), 'kitty');
  });

  test('an empty push means no focused app', () {
    expect((make()..pushFromShell('')).current(), isNull);
  });

  test('clippy ids are not the last external app', () {
    final f = make()
      ..pushFromShell('kitty')
      ..pushFromShell('clippy')
      ..pushFromShell('io.clippy.Clippy');
    expect(f.lastExternal, 'kitty');
  });
}
