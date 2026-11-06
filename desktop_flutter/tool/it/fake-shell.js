// Stand-in for the GNOME extension's io.clippy.Shell, for isolated loops only
// (there is no gnome-shell there).
//   gjs -m fake-shell.js <answer-file> [--old]
// PointerMonitor answers "x y w h" from <answer-file>, re-read on every call.
// --old exports the 0.4.0 extension's interface, which has no PointerMonitor
// (GDBus then answers UnknownMethod). PasteChord(b) is logged, not performed.
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import System from 'system';

const [answerFile, mode] = System.programArgs;
const old = mode === '--old';
const xml = `<node><interface name="io.clippy.Shell">
  <method name="PasteChord"><arg type="b" direction="in" name="shifted"/></method>
  ${old ? '' : `<method name="PointerMonitor">
    <arg type="i" direction="out" name="x"/><arg type="i" direction="out" name="y"/>
    <arg type="i" direction="out" name="width"/><arg type="i" direction="out" name="height"/>
  </method>`}
</interface></node>`;
const read = (p) => new TextDecoder().decode(GLib.file_get_contents(p)[1]);

const impl = {
  PasteChord(shifted) { print(`fake-shell: PasteChord ${shifted} t=${Date.now()}`); },
  PointerMonitor() {
    const [x, y, w, h] = read(answerFile).trim().split(/\s+/).map(Number);
    print(`fake-shell: PointerMonitor -> ${x} ${y} ${w} ${h}`);
    return [x, y, w, h];
  },
};

const obj = Gio.DBusExportedObject.wrapJSObject(xml, impl);
obj.export(Gio.DBus.session, '/io/clippy/Shell');
Gio.bus_own_name(Gio.BusType.SESSION, 'io.clippy.Shell', Gio.BusNameOwnerFlags.NONE,
  null, () => print(`fake-shell: owned io.clippy.Shell${old ? ' (old)' : ''}`), () => print('fake-shell: name lost'));
new GLib.MainLoop(null, false).run();
