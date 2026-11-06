// v0.4.2's sync service as the baseline for tool/it/sync.sh --electron: the
// compiled desktop/dist-electron (built from desktop/electron at v0.4.2) under
// ELECTRON_RUN_AS_NODE=1, i.e. the Electron binary as plain Node — no window,
// no clipboard, no app. Refuses to run outside tool/it/netns.sh.
//
//   ELECTRON_RUN_AS_NODE=1 electron tool/it/electron_host.cjs <probe-dir> <db>
//
// Commands are lines appended to <probe-dir>/cmd: pair (writes qr.json),
// send <clipId> [deviceId], captured <text>, unpair <deviceId>, theme.
// Results are logged as "[sync] …".
const path = require('node:path');
const fs = require('node:fs');
if (process.env.CLIPPY_NETNS !== '1') {
  console.error('electron_host runs only inside tool/it/netns.sh');
  process.exit(2);
}
const desktop = path.resolve(__dirname, '../../../desktop');
const log = (s) => console.log(`[sync] ${s}`);
const [dir, dbPath] = process.argv.slice(2);
// As Node, require('electron') is the binary's path: the sync code only asks
// the app for its version and its data folder.
const Module = require('node:module');
const realLoad = Module._load;
Module._load = function (request, ...rest) {
  if (request === 'electron') return { app: { getVersion: () => '0.4.2', getPath: () => dir, getName: () => 'clippy' } };
  return realLoad.call(this, request, ...rest);
};
// The mDNS publish, recorded instead of sent (the namespace has only lo).
const bonjour = require(path.join(desktop, 'node_modules/bonjour-service'));
bonjour.Bonjour.prototype.publish = function (o) {
  log(`mdns publish ${JSON.stringify({ name: o.name, type: o.type, protocol: o.protocol, port: o.port, txt: o.txt })}`);
  return { stop: (cb) => cb && cb() };
};
bonjour.Bonjour.prototype.destroy = function () {};
const { Db } = require(path.join(desktop, 'dist-electron/db.js'));
const { SyncService } = require(path.join(desktop, 'dist-electron/sync/sync-service.js'));

const db = new Db(dbPath);
const svc = new SyncService({
  db,
  isOutgoingEnabled: () => true,
  isIncomingEnabled: () => true,
  onConnStateChange: (state, name) => log(`state ${state} ${name ?? ''}`),
  onRemoteClipInserted: (id) => log(`remote clip ${id}`),
  onTransferProgress: (p) => {
    if (p.done || p.state === 'done' || p.state === 'failed' || p.state === 'cancelled') log(`transfer ${JSON.stringify(p)}`);
  },
});

async function run(line) {
  const [cmd, ...rest] = line.trim().split(' ');
  try {
    if (cmd === 'pair') {
      const r = await svc.beginPairing('studio');
      fs.writeFileSync(path.join(dir, 'qr.json'), JSON.stringify(r.payload));
      log(`pair waiting ${r.payload.qr_id}`);
    } else if (cmd === 'send') {
      const [clipId, deviceId] = rest;
      if (deviceId) await svc.sendClipToDevice(Number(clipId), deviceId);
      else await svc.sendClipToPeer(Number(clipId));
      log(`send ${clipId} ${deviceId ?? ''}`);
    } else if (cmd === 'captured') {
      const text = rest.join(' ');
      const r = db.insertClip('text', Buffer.from(text), 'text/plain', text.slice(0, 280), null, Date.now());
      if (r.wasNew) svc.onLocalClip(r.id, 'text');
      log(`captured ${r.id}`);
    } else if (cmd === 'unpair') {
      await svc.unpairDevice(rest[0]);
      log(`unpaired ${rest[0]}`);
    } else if (cmd === 'theme') {
      await svc.sendTheme('dark', '#FF6B6B');
      log('theme sent');
    }
  } catch (e) {
    log(`${cmd} failed ${e}`);
  }
}

(async () => {
  await svc.start();
  log('ready');
  const cmdFile = path.join(dir, 'cmd');
  fs.writeFileSync(cmdFile, '', { flag: 'a' });
  let offset = 0;
  let busy = false;
  setInterval(async () => {
    if (busy) return;
    busy = true;
    const all = fs.readFileSync(cmdFile, 'utf8');
    // The last piece is '' after a newline, or a line still being written.
    const complete = all.slice(offset).split('\n').slice(0, -1);
    for (const l of complete) {
      offset += Buffer.byteLength(l) + 1;
      if (l.trim()) await run(l);
    }
    busy = false;
  }, 100);
})();
