// v0.4.2's own code making (or reading back) a profile, for tool/it/upgrade.sh
// (plan 7 Task 9). Runs as Electron's main process with real safeStorage, from
// a temp app folder named "clippy" (v0.4.2's name, so the keyring item is the
// one v0.4.2 uses), and only inside tool/it/session.sh.
//
//   electron <appdir> --no-sandbox --password-store=gnome-libsecret <make|read> <desktop> <db> <out.json>
//
// make: three clips (text, link, image), a favourite, a pin, the codes in
// <dir of out>/codes.json and a paired phone. Both modes write each code's
// value now, with the time, to <out.json>.
const { app } = require('electron');
const path = require('node:path');
const fs = require('node:fs');
if (process.env.CLIPPY_ISOLATED !== '1') {
  console.error('make_v042_profile runs only inside tool/it/session.sh');
  process.exit(2);
}
const [mode, desktop, dbPath, out] = process.argv.slice(-4);
app.whenReady().then(() => {
  let result;
  try {
    const { Db } = require(path.join(desktop, 'dist-electron/db.js'));
    const { CodesService } = require(path.join(desktop, 'dist-electron/codes.js'));
    fs.mkdirSync(path.dirname(dbPath), { recursive: true });
    const db = new Db(dbPath);
    const codes = new CodesService(db);
    result = { storage: codes.storage() };
    if (mode === 'make') {
      const t = Date.now();
      const text = db.insertClip('text', Buffer.from('hello from 0.4.2'), 'text/plain', 'hello from 0.4.2', 'kitty', t - 5000);
      const link = db.insertClip('link', Buffer.from('https://example.com/a'), 'text/plain', 'https://example.com/a', 'firefox', t - 4000);
      const png = fs.readFileSync(path.join(path.dirname(out), 'img.png'));
      const img = db.insertClip('image', png, 'image/png', 'Image 64×40', 'gimp', t - 3000);
      db.setThumbnail(img.id, png);
      db.raw().prepare('UPDATE clips SET is_favorite = 1 - is_favorite WHERE id = ?').run(text.id);
      db.raw().prepare('UPDATE clips SET is_pinned = 1 - is_pinned WHERE id = ?').run(link.id);
      result.added = JSON.parse(fs.readFileSync(path.join(path.dirname(out), 'codes.json'), 'utf8')).map((c) => codes.add(c));
      db.raw()
        .prepare('INSERT OR REPLACE INTO paired_devices(device_id, name, pubkey, psk, paired_at, last_seen) VALUES (?, ?, ?, ?, ?, ?)')
        .run('phone-1', 'Pixel 8', Buffer.alloc(32, 3), Buffer.alloc(32, 7), t, t);
    }
    const at = Date.now();
    result.at = at;
    result.codes = codes.list().map((c) => ({ issuer: c.issuer, code: codes.codeFor(c.id, at) }));
  } catch (e) {
    result = { error: String((e && e.stack) || e) };
  }
  fs.writeFileSync(out, JSON.stringify(result));
  app.exit(0);
});
