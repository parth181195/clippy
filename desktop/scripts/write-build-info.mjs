// Writes dist-electron/build-info.json (commit + build time) for Settings → About.
// Runs after tsc in `npm run package`; a missing git checkout just yields null.
import { execFileSync } from 'node:child_process';
import { writeFileSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
let commit = null;
try {
  commit = execFileSync('git', ['rev-parse', '--short', 'HEAD'], { cwd: root, encoding: 'utf8' }).trim() || null;
} catch {}
writeFileSync(join(root, 'dist-electron', 'build-info.json'), JSON.stringify({ commit, builtAt: new Date().toISOString() }) + '\n');
console.log(`build-info: ${commit ?? 'no commit'}`);
