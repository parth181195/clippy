// Stand-in for xdg-desktop-portal's Screenshot, for isolated loops only
// (plan 6 Task 9). There's no real picker headless.
//   gjs -m fake-portal.js <mode-file> <fixture.png> <settings.txt> <clip_offer>
// <mode-file> is re-read on every call:
//   ok      GNOME's order: the file, the same shot on the clipboard, then the Response;
//   late    the Response first, the clipboard copy 800 ms after;
//   cancel  Response 1 (the person pressed Esc in the picker), no file;
//   nocopy  the file and the Response only.
// Owning org.freedesktop.portal.Desktop takes every portal interface, and the
// Flutter embedder reads Settings at start, so Settings answers too, with what
// the real portal returns in an isolated session (fixtures/portal-settings.txt).
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import System from 'system';

const [modeFile, fixture, settingsFile, clipOffer] = System.programArgs;
const read = (p) => new TextDecoder().decode(GLib.file_get_contents(p)[1]).trim();
const settings = GLib.Variant.parse(new GLib.VariantType('(a{sa{sv}})'), read(settingsFile), null, null).get_child_value(0);

const shotXml = `<node>
  <interface name="org.freedesktop.portal.Screenshot">
    <method name="Screenshot">
      <arg type="s" direction="in" name="parent_window"/><arg type="a{sv}" direction="in" name="options"/>
      <arg type="o" direction="out" name="handle"/>
    </method>
    <property name="version" type="u" access="read"/>
  </interface>
</node>`;
const settingsXml = `<node>
  <interface name="org.freedesktop.portal.Settings">
    <method name="ReadAll">
      <arg type="as" direction="in" name="namespaces"/><arg type="a{sa{sv}}" direction="out" name="value"/>
    </method>
    <method name="Read">
      <arg type="s" direction="in" name="namespace"/><arg type="s" direction="in" name="key"/>
      <arg type="v" direction="out" name="value"/>
    </method>
    <method name="ReadOne">
      <arg type="s" direction="in" name="namespace"/><arg type="s" direction="in" name="key"/>
      <arg type="v" direction="out" name="value"/>
    </method>
    <signal name="SettingChanged"><arg type="s" name="namespace"/><arg type="s" name="key"/><arg type="v" name="value"/></signal>
    <property name="version" type="u" access="read"/>
  </interface>
</node>`;

const matches = (ns, patterns) =>
  patterns.length === 0 || patterns.some((p) => (p.endsWith('*') ? ns.startsWith(p.slice(0, -1)) : ns === p));

function lookup(ns, key) {
  const group = settings.lookup_value(ns, null);
  return group ? group.lookup_value(key, null) : null;
}

let shots = 0;
function copyToClipboard(path) {
  const l = new Gio.SubprocessLauncher({ flags: Gio.SubprocessFlags.STDOUT_SILENCE | Gio.SubprocessFlags.STDERR_SILENCE });
  l.setenv('GDK_BACKEND', 'x11', true);
  l.spawnv([clipOffer, '10', '--file', 'image/png', path]);
  print(`fake-portal: clipboard ${path} t=${Date.now()}`);
}

function respond(conn, sender, handle, code, results) {
  conn.emit_signal(sender, handle, 'org.freedesktop.portal.Request', 'Response',
    new GLib.Variant('(ua{sv})', [code, results]));
  print(`fake-portal: Response ${code} t=${Date.now()}`);
}

function screenshot(invocation, options) {
  const sender = invocation.get_sender();
  const token = options.handle_token ? options.handle_token.deepUnpack() : `t${Date.now()}`;
  const handle = `/org/freedesktop/portal/desktop/request/${sender.slice(1).replace(/\./g, '_')}/${token}`;
  invocation.return_value(new GLib.Variant('(o)', [handle]));
  const conn = invocation.get_connection();
  const mode = read(modeFile);
  print(`fake-portal: Screenshot mode=${mode} interactive=${options.interactive?.deepUnpack()} t=${Date.now()}`);
  if (mode === 'cancel') {
    GLib.timeout_add(GLib.PRIORITY_DEFAULT, 300, () => { respond(conn, sender, handle, 1, {}); return GLib.SOURCE_REMOVE; });
    return;
  }
  // Where GNOME saves it, named as GNOME names it.
  const dir = GLib.build_filenamev([GLib.get_home_dir(), 'Pictures', 'Screenshots']);
  GLib.mkdir_with_parents(dir, 0o755);
  const path = GLib.build_filenamev([dir, `Screenshot From 2026-11-07 10-11-${String(12 + shots++).padStart(2, '0')}.png`]);
  Gio.File.new_for_path(fixture).copy(Gio.File.new_for_path(path), Gio.FileCopyFlags.OVERWRITE, null, null);
  const ok = () => respond(conn, sender, handle, 0, { uri: new GLib.Variant('s', GLib.filename_to_uri(path, null)) });
  if (mode === 'late') {
    GLib.timeout_add(GLib.PRIORITY_DEFAULT, 300, () => { ok(); return GLib.SOURCE_REMOVE; });
    GLib.timeout_add(GLib.PRIORITY_DEFAULT, 1100, () => { copyToClipboard(path); return GLib.SOURCE_REMOVE; });
  } else if (mode === 'nocopy') {
    GLib.timeout_add(GLib.PRIORITY_DEFAULT, 300, () => { ok(); return GLib.SOURCE_REMOVE; });
  } else {
    GLib.timeout_add(GLib.PRIORITY_DEFAULT, 200, () => { copyToClipboard(path); return GLib.SOURCE_REMOVE; });
    GLib.timeout_add(GLib.PRIORITY_DEFAULT, 700, () => { ok(); return GLib.SOURCE_REMOVE; });
  }
}

const shotImpl = {
  ScreenshotAsync([, options], invocation) {
    screenshot(invocation, options);
  },
  get version() { return 2; },
};

const settingsImpl = {
  ReadAllAsync([namespaces], invocation) {
    const entries = [];
    for (let i = 0; i < settings.n_children(); i++) {
      const entry = settings.get_child_value(i);
      if (matches(entry.get_child_value(0).deepUnpack(), namespaces)) entries.push(entry);
    }
    invocation.return_value(GLib.Variant.new_tuple([GLib.Variant.new_array(new GLib.VariantType('{sa{sv}}'), entries)]));
  },
  ReadAsync([ns, key], invocation) {
    const v = lookup(ns, key);
    if (!v) return invocation.return_dbus_error('org.freedesktop.portal.Error.NotFound', 'Requested setting not found');
    invocation.return_value(new GLib.Variant('(v)', [new GLib.Variant('v', v)]));
  },
  ReadOneAsync([ns, key], invocation) {
    const v = lookup(ns, key);
    if (!v) return invocation.return_dbus_error('org.freedesktop.portal.Error.NotFound', 'Requested setting not found');
    invocation.return_value(new GLib.Variant('(v)', [v]));
  },
  get version() { return 2; },
};

// Held for the process's life: an exported object that's collected stops answering.
const exported = [[shotXml, shotImpl], [settingsXml, settingsImpl]].map(([x, impl]) => {
  const o = Gio.DBusExportedObject.wrapJSObject(x, impl);
  o.export(Gio.DBus.session, '/org/freedesktop/portal/desktop');
  return o;
});
globalThis.exported = exported;
Gio.bus_own_name(Gio.BusType.SESSION, 'org.freedesktop.portal.Desktop', Gio.BusNameOwnerFlags.NONE,
  null, () => print('fake-portal: owned org.freedesktop.portal.Desktop'), () => print('fake-portal: name lost'));
new GLib.MainLoop(null, false).run();
