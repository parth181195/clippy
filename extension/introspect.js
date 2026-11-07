// Whether a D-Bus introspection document lists a method. Gio only, with no
// shell imports, so `make test` can load it in plain gjs.
import Gio from 'gi://Gio';

export function listsMethod(xml, iface, name) {
  try {
    const info = Gio.DBusNodeInfo.new_for_xml(xml).lookup_interface(iface);
    return Boolean(info && info.lookup_method(name));
  } catch (_) {
    return false;
  }
}
