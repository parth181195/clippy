// Prints the accessible names in one process's AT-SPI tree, one per line, as
// a screen reader would walk it: gjs tool/it/a11y-tree.js <pid>
// Used by tool/it/a11y.sh, inside tool/it/session.sh only.
imports.gi.versions.Atspi = '2.0';
const Atspi = imports.gi.Atspi;

const pid = Number(ARGV[0]);
Atspi.init();
const desktop = Atspi.get_desktop(0);
let seen = 0;
function walk(node, depth) {
  if (node === null || depth > 40 || seen > 5000) return;
  seen++;
  let name = '';
  try { name = node.get_name() || ''; } catch (e) { return; }
  if (name) print(`${node.get_role_name()}: ${name.replace(/\n/g, ' | ')}`);
  let n = 0;
  try { n = node.get_child_count(); } catch (e) { return; }
  for (let i = 0; i < n; i++) {
    try { walk(node.get_child_at_index(i), depth + 1); } catch (e) {}
  }
}
for (let i = 0; i < desktop.get_child_count(); i++) {
  const app = desktop.get_child_at_index(i);
  try {
    if (app && app.get_process_id() === pid) walk(app, 0);
  } catch (e) {}
}
print(`# ${seen} nodes`);
