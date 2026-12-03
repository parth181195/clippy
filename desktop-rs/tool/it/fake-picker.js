// Stand-in for xdg-desktop-portal's Screenshot.PickColor, for isolated runs only.
//   gjs -m fake-picker.js <mode-file>     ok | cancel, re-read on every call
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import System from 'system';

const xml = `<node><interface name="org.freedesktop.portal.Screenshot"><method name="PickColor">
  <arg type="s" direction="in"/><arg type="a{sv}" direction="in"/><arg type="o" direction="out"/>
</method></interface></node>`;
const impl = {
  PickColorAsync([, options], invocation) {
    const sender = invocation.get_sender(), conn = invocation.get_connection();
    const handle = `/org/freedesktop/portal/desktop/request/${sender.slice(1).replace(/\./g, '_')}/${options.handle_token.deepUnpack()}`;
    const mode = new TextDecoder().decode(GLib.file_get_contents(System.programArgs[0])[1]).trim();
    // The Response first: one that beats the call's reply isn't missed.
    conn.emit_signal(sender, handle, 'org.freedesktop.portal.Request', 'Response', new GLib.Variant('(ua{sv})',
      mode === 'ok' ? [0, { color: new GLib.Variant('(ddd)', [0xe9 / 255, 0x56 / 255, 0x78 / 255]) }] : [1, {}]));
    invocation.return_value(new GLib.Variant('(o)', [handle]));
  },
};
globalThis.exported = Gio.DBusExportedObject.wrapJSObject(xml, impl);
globalThis.exported.export(Gio.DBus.session, '/org/freedesktop/portal/desktop');
Gio.bus_own_name(Gio.BusType.SESSION, 'org.freedesktop.portal.Desktop', Gio.BusNameOwnerFlags.NONE, null, null, null);
new GLib.MainLoop(null, false).run();
