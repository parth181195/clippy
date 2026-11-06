import 'package:clippy_desktop/shell/focused_app.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  var now = DateTime(2026, 11, 6, 12);
  FocusedApp make() => FocusedApp(clock: () => now, fallback: () => 'xdotool-app');

  test('shell push wins for 5 s, then falls back', () {
    final f = make()..pushFromShell('org.gnome.Nautilus');
    expect(f.current(), 'org.gnome.Nautilus');
    now = now.add(const Duration(milliseconds: 4900));
    expect(f.current(), 'org.gnome.Nautilus');
    now = now.add(const Duration(milliseconds: 200));
    expect(f.current(), 'xdotool-app');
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
