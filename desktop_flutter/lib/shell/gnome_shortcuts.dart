import 'dart:async';
import 'dart:io';

import '../app/mem.dart' show logLine;

/// Clippy's global shortcuts as GNOME *custom* keyboard shortcuts that call
/// `io.clippy.App` over D-Bus: a port of v0.4.2's gnome-shortcut.ts, with the
/// same paths, names, commands and list order (PX-09–PX-12), so either app
/// keeps the other's bindings working.
typedef GsettingsRunner = Future<String> Function(List<String> args);

const _base = '/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/clippy-';
const _schemaParent = 'org.gnome.settings-daemon.plugins.media-keys';
const _schemaCustom = 'org.gnome.settings-daemon.plugins.media-keys.custom-keybinding';

/// Each action and the `io.clippy.App` method it calls, in v0.4.2's order.
const shortcutActions = {
  'toggle': 'TogglePanel',
  'paste-last': 'PasteLast',
  'toggle-incognito': 'ToggleIncognito',
  'pick-color': 'PickColor',
  'codes': 'OpenCodes',
  // M6, after v0.4.2's five: v0.4.2's purge removes it on a downgrade.
  'screenshot': 'TakeScreenshot',
};

/// The chords that may be empty: an empty one removes its binding (PX-11).
const optionalShortcuts = {'pick-color', 'codes', 'screenshot'};

String _pathFor(String action) => '$_base$action/';

/// `Ctrl+Alt+Shift+V` → `<Control><Alt><Shift>v`.
String toGnomeBinding(String chord) => chord.split('+').map((p) {
      final s = p.trim();
      if (RegExp(r'^(ctrl|control)$', caseSensitive: false).hasMatch(s)) return '<Control>';
      if (RegExp(r'^(alt|option)$', caseSensitive: false).hasMatch(s)) return '<Alt>';
      if (RegExp(r'^shift$', caseSensitive: false).hasMatch(s)) return '<Shift>';
      if (RegExp(r'^(super|meta|cmd|command)$', caseSensitive: false).hasMatch(s)) return '<Super>';
      return s.toLowerCase();
    }).join();

/// `<Primary><Alt>t` and `<Alt><Control>T` → `alt+control+t`.
String _normBinding(String b) {
  final mods = <String>{};
  final key = b
      .replaceAllMapped(RegExp(r'<([^>]+)>'), (m) {
        final k = m[1]!.toLowerCase();
        mods.add(k == 'primary' || k == 'ctrl' ? 'control' : k == 'meta' ? 'super' : k);
        return '';
      })
      .trim()
      .toLowerCase();
  return [...(mods.toList()..sort()), key].join('+');
}

String _human(String key) {
  final s = key.replaceAll('-', ' ');
  return s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
}

String _unquote(String s) => s.replaceAll(RegExp(r"^'|'$"), '');

/// The shell and WM schemas a Clippy chord could shadow.
const _conflictSchemas = [
  ('org.gnome.desktop.wm.keybindings', 'GNOME'),
  ('org.gnome.shell.keybindings', 'GNOME Shell'),
  ('org.gnome.mutter.keybindings', 'GNOME'),
  ('org.gnome.settings-daemon.plugins.media-keys', 'GNOME'),
];

/// Our own paths, current or from older builds.
bool _isOurs(String path) => path.contains('/custom-keybindings/clippy');

Future<String> _gsettings(List<String> args) async {
  final r = await Process.run('gsettings', args);
  if (r.exitCode != 0) throw ProcessException('gsettings', args, '${r.stderr}'.trim(), r.exitCode);
  return '${r.stdout}'.trim();
}

class GnomeShortcuts {
  GnomeShortcuts({GsettingsRunner? run, this.rearm = const Duration(milliseconds: 500)}) : _run = run ?? _gsettings;

  final GsettingsRunner _run;

  /// Long enough for gsd-media-keys to act on the blank before the restore.
  final Duration rearm;

  /// Installs run one at a time, in order.
  Future<void> _busy = Future.value();

  /// Done when every queued install, and its re-arm, is.
  Future<void> get idle => _busy;

  void _log(String m) => logLine('[gnome-shortcut] $m');

  /// Writes every chord, keyed by [shortcutActions]' names (at start and on
  /// every change, PX-09). Never throws: without GNOME it logs and moves on.
  /// Done once they're written; a re-arm's restore follows 500 ms later, and
  /// the next install waits for it.
  Future<void> installAll(Map<String, String> chords) {
    final written = Completer<void>();
    // A failed step never stalls the installs queued behind it.
    _busy = _busy.catchError((Object _) {}).then((_) async {
      try {
        final purged = await _purgeLegacy();
        for (final action in shortcutActions.keys) {
          final chord = chords[action] ?? '';
          // An empty required chord is written empty, as v0.4.2 does, so
          // an old binding doesn't stay live.
          if (chord.isEmpty && optionalShortcuts.contains(action)) {
            await _remove(action);
          } else {
            await _install(action, chord);
          }
        }
        if (purged) {
          await _rearm(chords, blanked: written.complete);
        }
      } finally {
        if (!written.isCompleted) written.complete();
      }
    });
    return written.future;
  }

  Future<List<String>> _currentList() async {
    try {
      final raw = await _run(['get', _schemaParent, 'custom-keybindings']);
      return [for (final m in RegExp(r"'([^']+)'").allMatches(raw)) m[1]!];
    } catch (_) {
      return [];
    }
  }

  Future<void> _setList(List<String> paths) => _run([
        'set',
        _schemaParent,
        'custom-keybindings',
        paths.isEmpty ? '@as []' : '[${paths.map((p) => "'$p'").join(', ')}]',
      ]);

  Future<bool> _install(String action, String chord) async {
    try {
      final path = _pathFor(action);
      final list = await _currentList();
      if (!list.contains(path)) await _setList([...list, path]);
      final method = shortcutActions[action]!;
      final call = 'gdbus call --session --dest io.clippy.App --object-path /io/clippy/App --method io.clippy.App.$method';
      // Toggle doubles as "start Clippy": when nothing owns io.clippy.App it
      // launches one. gsd-media-keys spawns without a shell, hence sh -c.
      final command = action == 'toggle' ? "sh -c '$call >/dev/null 2>&1 || gtk-launch clippy'" : call;
      await _run(['set', '$_schemaCustom:$path', 'name', 'Clippy: $action']);
      await _run(['set', '$_schemaCustom:$path', 'command', command]);
      await _run(['set', '$_schemaCustom:$path', 'binding', toGnomeBinding(chord)]);
      _log('$action → $chord (${toGnomeBinding(chord)}) → io.clippy.App.$method');
      return true;
    } catch (e) {
      _log('install $action failed: $e');
      return false;
    }
  }

  Future<void> _remove(String action) async {
    try {
      final path = _pathFor(action);
      final list = await _currentList();
      if (list.contains(path)) await _setList([for (final p in list) if (p != path) p]);
    } catch (_) {}
  }

  /// Older builds registered …/clippy/ and …/clippy-toggle/; left in place they
  /// bind the same chord twice and gsd-media-keys fails to grab it.
  Future<bool> _purgeLegacy() async {
    try {
      final current = shortcutActions.keys.map(_pathFor).toSet();
      final list = await _currentList();
      final kept = [for (final p in list) if (!_isOurs(p) || current.contains(p)) p];
      if (kept.length != list.length) {
        await _setList(kept);
        _log('removed legacy bindings: ${list.where((p) => !kept.contains(p)).join(', ')}');
        return true;
      }
    } catch (_) {}
    return false;
  }

  /// gsd-media-keys grabs each shortcut when it starts and never retries one
  /// that failed; after a purge freed a chord, blank ours and restore them
  /// once gsd has seen the blank, so it grabs afresh (PX-12).
  Future<void> _rearm(Map<String, String> chords, {required void Function() blanked}) async {
    final live = [for (final a in shortcutActions.keys) if ((chords[a] ?? '').isNotEmpty) (a, chords[a]!)];
    Future<void> setBinding(String action, String value) =>
        _run(['set', '$_schemaCustom:${_pathFor(action)}', 'binding', value]);
    try {
      for (final (a, _) in live) {
        await setBinding(a, '');
      }
    } catch (_) {}
    blanked();
    await Future<void>.delayed(rearm);
    try {
      for (final (a, chord) in live) {
        await setBinding(a, toGnomeBinding(chord));
      }
      _log('re-armed ${live.map((e) => e.$1).join(', ')} after removing legacy bindings');
    } catch (e) {
      _log('re-arm failed: $e');
    }
  }

  /// The GNOME binding that already uses [chord], e.g. "GNOME Shell: Toggle
  /// message tray", or null (PX-08). Our own bindings don't count.
  Future<String?> findConflict(String chord) async {
    if (chord.isEmpty) return null;
    final want = _normBinding(toGnomeBinding(chord));
    for (final (schema, label) in _conflictSchemas) {
      try {
        for (final line in (await _run(['list-recursively', schema])).split('\n')) {
          final m = RegExp(r'^\S+\s+(\S+)\s+(.*)$').firstMatch(line);
          if (m == null) continue;
          final bindings = [for (final b in RegExp(r"'([^']*)'").allMatches(m[2]!)) _normBinding(b[1]!)];
          if (bindings.contains(want)) return '$label: ${_human(m[1]!)}';
        }
      } catch (_) {} // a schema this GNOME doesn't have
    }
    try {
      for (final path in await _currentList()) {
        if (_isOurs(path)) continue;
        final binding = _unquote(await _run(['get', '$_schemaCustom:$path', 'binding']));
        if (_normBinding(binding) == want) {
          return 'Custom shortcut “${_unquote(await _run(['get', '$_schemaCustom:$path', 'name']))}”';
        }
      }
    } catch (_) {}
    return null;
  }
}
