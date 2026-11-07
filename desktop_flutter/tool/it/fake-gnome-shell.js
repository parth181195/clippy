// Stand-in for gnome-shell's org.gnome.Shell.Extensions, for isolated loops
// only: GetExtensionInfo answers a state (2 = disabled until enabled, then 1),
// EnableExtension enables. Each call is printed.
//   gjs -m fake-gnome-shell.js
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';

const xml = `<node><interface name="org.gnome.Shell.Extensions">
  <method name="GetExtensionInfo"><arg type="s" direction="in" name="uuid"/><arg type="a{sv}" direction="out" name="info"/></method>
  <method name="EnableExtension"><arg type="s" direction="in" name="uuid"/><arg type="b" direction="out" name="ok"/></method>
</interface></node>`;
let state = 2;
const impl = {
  GetExtensionInfo(uuid) {
    print(`fake-gnome-shell: GetExtensionInfo ${uuid} -> ${state}`);
    return { state: new GLib.Variant('d', state) };
  },
  EnableExtension(uuid) {
    print(`fake-gnome-shell: EnableExtension ${uuid}`);
    state = 1;
    return true;
  },
};
const obj = Gio.DBusExportedObject.wrapJSObject(xml, impl);
obj.export(Gio.DBus.session, '/org/gnome/Shell');
Gio.bus_own_name(Gio.BusType.SESSION, 'org.gnome.Shell', Gio.BusNameOwnerFlags.NONE,
  null, () => print('fake-gnome-shell: owned org.gnome.Shell'), () => print('fake-gnome-shell: name lost'));
new GLib.MainLoop(null, false).run();
