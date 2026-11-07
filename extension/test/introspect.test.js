// gjs -m test/introspect.test.js: the top bar shows "Take screenshot…" only
// for an app that lists TakeScreenshot (plan 6 Task 7).
import System from 'system';
import { listsMethod } from '../introspect.js';

const doc = (methods) => `<!DOCTYPE node PUBLIC "-//freedesktop//DTD D-BUS Object Introspection 1.0//EN"
  "http://www.freedesktop.org/standards/dbus/1.0/introspect.dtd">
<node>
  <interface name="org.freedesktop.DBus.Introspectable">
    <method name="Introspect"><arg name="xml_data" type="s" direction="out"/></method>
  </interface>
  <interface name="io.clippy.App">
${methods.map((m) => `    <method name="${m}"/>`).join('\n')}
  </interface>
</node>`;

const v042 = ['TogglePanel', 'Show', 'Hide', 'PasteLast', 'ToggleIncognito', 'PickColor', 'ClipboardChanged', 'OpenCodes', 'Quit'];
const cases = [
  ['the app', doc([...v042, 'TakeScreenshot']), true],
  ['v0.4.2', doc(v042), false],
  ['another interface', doc([]).replace('</node>', '<interface name="x.Y"><method name="TakeScreenshot"/></interface></node>'), false],
  ['garbage', 'not xml <', false],
  ['empty', '', false],
];
let failed = 0;
for (const [name, xml, want] of cases) {
  const got = listsMethod(xml, 'io.clippy.App', 'TakeScreenshot');
  print(`${got === want ? 'ok  ' : 'FAIL'} ${name}: ${got}`);
  if (got !== want) failed++;
}
System.exit(failed ? 1 : 0);
