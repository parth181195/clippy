import 'package:clippy_desktop/data/settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('settings round-trip with Electron key names', () {
    final s = Settings.fromRows({'history_size': '800', 'sound_on_copy': 'false', 'panel_position': 'left'});
    expect((s.historySize, s.soundOnCopy, s.panelPosition), (800, false, 'left'));
    expect(Settings.fromRows({}).hotkeyPanel, 'Ctrl+Alt+Shift+V');
    expect(s.toRows()['sound_on_copy'], 'false');
  });

  test('hotkey_screenshot round-trips; unset by default (M6)', () {
    expect(Settings.fromRows({}).hotkeyScreenshot, '');
    final s = Settings.fromRows({'hotkey_screenshot': 'Super+Shift+S'});
    expect((s.hotkeyScreenshot, s.toRows()['hotkey_screenshot']), ('Super+Shift+S', 'Super+Shift+S'));
  });

  test('bad numbers fall back to the defaults, as Electron parseInt || default does', () {
    final s = Settings.fromRows({'history_size': 'lots', 'polling_ms': '0'});
    expect((s.historySize, s.pollingMs), (500, 300));
  });

  test('the crash-report choice is read back (P14-07)', () {
    expect(Settings.fromRows({'error_reporting': 'false'}).errorReporting, isFalse);
    expect(Settings.fromRows({}).toRows()['error_reporting'], 'true');
  });
}
