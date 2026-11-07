import 'package:clippy_desktop/shell/gnome_shortcuts.dart';
import 'package:flutter_test/flutter_test.dart';

/// gsettings as a map: `get` prints what `set` stored, strings quoted the
/// way GVariant prints them; `list-recursively` prints the schema's keys.
class FakeGsettings {
  final values = <String, String>{};
  final calls = <String>[];
  final lists = <String, String>{};

  Future<String> call(List<String> args) async {
    calls.add(args.join(' '));
    switch (args) {
      case ['get', final schema, final key]:
        final v = values['$schema $key'];
        if (v != null) return v;
        if (key == 'custom-keybindings') return '@as []';
        return "''";
      case ['set', final schema, final key, final value]:
        values['$schema $key'] = key == 'custom-keybindings' ? value : "'$value'";
        return '';
      case ['list-recursively', final schema]:
        final l = lists[schema];
        if (l == null) throw Exception('No such schema “$schema”');
        return l;
    }
    throw Exception('unexpected: $args');
  }
}

const parent = 'org.gnome.settings-daemon.plugins.media-keys';
const custom = 'org.gnome.settings-daemon.plugins.media-keys.custom-keybinding';
const base = '/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/clippy-';
const chords = {
  'toggle': 'Ctrl+Alt+Shift+V',
  'paste-last': 'Ctrl+Alt+V',
  'toggle-incognito': 'Ctrl+Shift+I',
  'pick-color': '',
  'codes': 'Super+Alt+K',
};

void main() {
  test('toGnomeBinding matches v0.4.2', () {
    expect(toGnomeBinding('Ctrl+Alt+Shift+V'), '<Control><Alt><Shift>v');
    expect(toGnomeBinding('Super+F12'), '<Super>f12');
    expect(toGnomeBinding('Command+Option+K'), '<Super><Alt>k');
  });

  test("installAll writes v0.4.2's paths, names, commands and list order; empty chords are removed (PX-09–11)",
      () async {
    final g = FakeGsettings();
    await GnomeShortcuts(run: g.call).installAll(chords);
    expect(g.values['$parent custom-keybindings'],
        "['${base}toggle/', '${base}paste-last/', '${base}toggle-incognito/', '${base}codes/']");
    String v(String action, String key) => g.values['$custom:$base$action/ $key']!;
    expect(v('toggle', 'name'), "'Clippy: toggle'");
    expect(v('toggle', 'binding'), "'<Control><Alt><Shift>v'");
    expect(
        v('toggle', 'command'),
        "'sh -c 'gdbus call --session --dest io.clippy.App --object-path /io/clippy/App "
        "--method io.clippy.App.TogglePanel >/dev/null 2>&1 || gtk-launch clippy''");
    expect(v('paste-last', 'command'),
        "'gdbus call --session --dest io.clippy.App --object-path /io/clippy/App --method io.clippy.App.PasteLast'");
    expect(v('toggle-incognito', 'command'), endsWith("io.clippy.App.ToggleIncognito'"));
    expect(v('codes', 'command'), endsWith("io.clippy.App.OpenCodes'"));
    expect(v('codes', 'binding'), "'<Super><Alt>k'");
    expect(g.values.keys.where((k) => k.contains('pick-color')), isEmpty);

    // M6's screenshot: set, it follows v0.4.2's five; cleared, it goes.
    await GnomeShortcuts(run: g.call).installAll({...chords, 'screenshot': 'Super+Shift+S'});
    expect(g.values['$parent custom-keybindings'],
        "['${base}toggle/', '${base}paste-last/', '${base}toggle-incognito/', '${base}codes/', '${base}screenshot/']");
    expect(v('screenshot', 'name'), "'Clippy: screenshot'");
    expect(v('screenshot', 'command'),
        "'gdbus call --session --dest io.clippy.App --object-path /io/clippy/App --method io.clippy.App.TakeScreenshot'");
    await GnomeShortcuts(run: g.call).installAll(chords); // cleared: out of the list, as v0.4.2 removes one
    expect(g.values['$parent custom-keybindings'], endsWith("'${base}codes/']"));

    // Clearing an optional chord takes it out of the list (PX-11).
    await GnomeShortcuts(run: g.call).installAll({...chords, 'codes': ''});
    expect(g.values['$parent custom-keybindings'],
        "['${base}toggle/', '${base}paste-last/', '${base}toggle-incognito/']");
  });

  test("other apps' shortcuts stay, in place", () async {
    final g = FakeGsettings()..values['$parent custom-keybindings'] = "['/x/custom0/', '/x/custom1/']";
    await GnomeShortcuts(run: g.call).installAll(chords);
    expect(g.values['$parent custom-keybindings'], startsWith("['/x/custom0/', '/x/custom1/', '${base}toggle/'"));
  });

  test('legacy entries are purged, then the bindings blanked and restored after 500 ms (PX-12)', () async {
    final g = FakeGsettings()
      ..values['$parent custom-keybindings'] =
          "['/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/clippy/', '/x/custom0/', "
              "'/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/clippy-toggle/']";
    final s = GnomeShortcuts(run: g.call, rearm: const Duration(milliseconds: 40));
    await s.installAll(chords);
    expect(g.values['$parent custom-keybindings'],
        "['/x/custom0/', '${base}toggle/', '${base}paste-last/', '${base}toggle-incognito/', '${base}codes/']");
    expect(g.values['$custom:${base}toggle/ binding'], "''"); // blanked
    await s.idle;
    expect(g.values['$custom:${base}toggle/ binding'], "'<Control><Alt><Shift>v'");
    expect(g.values['$custom:${base}codes/ binding'], "'<Super><Alt>k'");
  });

  test('no purge, no re-arm', () async {
    final g = FakeGsettings();
    final s = GnomeShortcuts(run: g.call, rearm: const Duration(milliseconds: 40));
    await s.installAll(chords);
    await s.idle;
    expect(g.calls.where((c) => c.endsWith("binding ")), isEmpty);
  });

  test("gsettings failing (no GNOME) is no error", () async {
    final s = GnomeShortcuts(run: (_) async => throw Exception('gsettings: not found'));
    await s.installAll(chords);
    expect(await s.findConflict('Ctrl+Alt+T'), isNull);
  });

  test('installs run one at a time, the last one winning', () async {
    final g = FakeGsettings();
    final s = GnomeShortcuts(run: g.call);
    final a = s.installAll(chords);
    final b = s.installAll({...chords, 'toggle': 'Super+V'});
    await Future.wait([a, b]);
    expect(g.values['$custom:${base}toggle/ binding'], "'<Super>v'");
  });

  test('findConflict names the GNOME binding, order- and alias-blind; ours are ignored (PX-08)', () async {
    final g = FakeGsettings()
      ..lists['org.gnome.desktop.wm.keybindings'] = "org.gnome.desktop.wm.keybindings close ['<Alt>F4']\n"
          "org.gnome.desktop.wm.keybindings switch-to-workspace-left ['<Super>Page_Up', '<Primary><Alt>Left']"
      ..lists['org.gnome.shell.keybindings'] = "org.gnome.shell.keybindings toggle-message-tray ['<Super>v', '<Super>m']"
      ..values['$parent custom-keybindings'] = "['/x/custom0/', '${base}toggle/']"
      ..values['$custom:/x/custom0/ binding'] = "'<Control><Alt>t'"
      ..values['$custom:/x/custom0/ name'] = "'Terminal'"
      ..values['$custom:${base}toggle/ binding'] = "'<Control><Alt><Shift>v'";
    final s = GnomeShortcuts(run: g.call);
    expect(await s.findConflict('Ctrl+Alt+Left'), 'GNOME: Switch to workspace left');
    expect(await s.findConflict('Super+V'), 'GNOME Shell: Toggle message tray');
    expect(await s.findConflict('Alt+Ctrl+T'), 'Custom shortcut “Terminal”');
    expect(await s.findConflict('Ctrl+Alt+Shift+V'), isNull);
    expect(await s.findConflict(''), isNull);
  });

  // Final review: v0.4.2 always writes the three required chords, an empty one
  // as an empty binding, so an old binding never stays live.
  test('an empty required chord is written empty, not skipped', () async {
    final g = FakeGsettings();
    await GnomeShortcuts(run: g.call).installAll({...chords, 'toggle': 'Ctrl+Alt+Shift+V'});
    await GnomeShortcuts(run: g.call).installAll({...chords, 'toggle': ''});
    expect(g.values['$custom:${base}toggle/ binding'], "''");
    expect(g.values['$parent custom-keybindings'], contains('${base}toggle/'));
  });
}
