// Stand-in for avahi-daemon on tool/it/netns.sh's private system bus, so the
// app's mDNS publish is seen without touching the owner's Avahi or the LAN.
//   gjs -m fake-avahi.js
// Every AddService is logged as "fake-avahi: AddService {json}".
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';

if (!GLib.getenv('DBUS_SYSTEM_BUS_ADDRESS')?.includes('clippy-netns')) {
  printerr('fake-avahi runs only on tool/it/netns.sh\'s private system bus');
  imports.system.exit(2);
}
const bus = Gio.DBus.system;
const serverXml = `<node><interface name="org.freedesktop.Avahi.Server">
  <method name="EntryGroupNew"><arg type="o" direction="out"/></method>
  <method name="GetAlternativeServiceName"><arg type="s" direction="in"/><arg type="s" direction="out"/></method>
</interface></node>`;
const groupXml = `<node><interface name="org.freedesktop.Avahi.EntryGroup">
  <method name="AddService">
    <arg type="i" direction="in"/><arg type="i" direction="in"/><arg type="u" direction="in"/>
    <arg type="s" direction="in"/><arg type="s" direction="in"/><arg type="s" direction="in"/>
    <arg type="s" direction="in"/><arg type="q" direction="in"/><arg type="aay" direction="in"/>
  </method>
  <method name="Commit"/><method name="Reset"/><method name="Free"/>
  <signal name="StateChanged"><arg type="i"/><arg type="s"/></signal>
</interface></node>`;
let n = 0;
const groups = [];
const server = Gio.DBusExportedObject.wrapJSObject(serverXml, {
  EntryGroupNew() {
    const path = `/Client1/EntryGroup${++n}`;
    const g = Gio.DBusExportedObject.wrapJSObject(groupXml, {
      AddService(iface, proto, flags, name, type, domain, host, port, txt) {
        const t = txt.map((b) => new TextDecoder().decode(new Uint8Array(b)));
        print(`fake-avahi: AddService ${JSON.stringify({ name, type, port, txt: t, iface, proto })}`);
      },
      Commit() { print('fake-avahi: Commit'); },
      Reset() {},
      Free() { print('fake-avahi: Free'); },
    });
    g.export(bus, path);
    groups.push(g);
    return path;
  },
  GetAlternativeServiceName(name) { return `${name} #2`; },
});
server.export(bus, '/');
Gio.bus_own_name_on_connection(bus, 'org.freedesktop.Avahi', Gio.BusNameOwnerFlags.NONE,
  () => print('fake-avahi: owned org.freedesktop.Avahi'), () => print('fake-avahi: name lost'));
new GLib.MainLoop(null, false).run();
