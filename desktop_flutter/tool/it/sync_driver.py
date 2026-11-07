"""The sync wire, step by step, against a desktop host (tool/it/sync.sh runs it
inside a private network namespace). The host is v0.4.2's own sync code
(--host electron) or the Flutter build (--host flutter). Each step prints its
observations; where the host's expected result differs (a plan 5 Call), the
step names the Call. Exit 1 if any expectation for this host fails.
"""
import argparse, base64, hashlib, json, os, sqlite3, subprocess, sys, time

ap = argparse.ArgumentParser()
ap.add_argument('--host', choices=['electron', 'flutter'], required=True)
ap.add_argument('--dir', required=True)          # probe dir: cmd, qr.json
ap.add_argument('--db', required=True)
ap.add_argument('--phone', required=True)        # the compiled fake phone
ap.add_argument('--log', required=True)          # the host's log
ap.add_argument('--quick', action='store_true')
ap.add_argument('--capture', default='')         # flutter: a command that copies its argument
ap.add_argument('--avahi-log', default='')       # flutter: tool/it/fake-avahi.js's log
a = ap.parse_args()
E = a.host == 'electron'
fails = 0

def say(ok, what, call=None):
    global fails
    tag = 'OK  ' if ok else 'FAIL'
    print(f'{tag} {what}' + (f'  [{call}]' if call else ''), flush=True)
    fails += not ok

def note(what):
    print(f'     {what}', flush=True)

def cmd(line):
    with open(os.path.join(a.dir, 'cmd'), 'a') as f:
        f.write(line + '\n')

def log_has(text, timeout=3.0):
    end = time.time() + timeout
    while time.time() < end:
        if text in open(a.log, errors='replace').read():
            return True
        time.sleep(0.1)
    return False

def db():
    c = sqlite3.connect(a.db, timeout=5)
    c.row_factory = sqlite3.Row
    return c

def phone(*args, state='phone', listen=2.5, background=False):
    argv = [a.phone, '--state', os.path.join(a.dir, state), '--host', '127.0.0.1', '--listen', str(listen), *args]
    if background:
        return subprocess.Popen(argv, stdout=subprocess.PIPE, text=True)
    out = subprocess.run(argv, capture_output=True, text=True, timeout=listen + 20).stdout
    return [json.loads(l) for l in out.splitlines() if l.startswith('{')]

def lines_of(proc):
    out, _ = proc.communicate(timeout=30)
    return [json.loads(l) for l in out.splitlines() if l.startswith('{')]

def got(tr, type_=None):
    return [m for m in tr if m.get('dir') == 'in' and (type_ is None or m['type'] == type_)]

def acked(tr):
    hello = next((m['id'] for m in tr if m.get('event') == 'sent' and m['type'] == 'HELLO'), None)
    return any(m['payload'].get('ref_id') == hello for m in got(tr, 'ACK'))

def closed_by_desktop(tr):
    return any(m.get('event') == 'closed' and m.get('code') not in (1000, None) for m in tr) or \
        any(m.get('event') == 'closed' for m in tr) and not any(m.get('event') == 'sent' and m['type'] == 'CLIP_NEW' for m in tr)

def capture(text):
    if E:
        cmd(f'captured {text}')
    else:
        subprocess.run([a.capture, text], check=True)

# --- seed: what the history holds before pairing ------------------------
secret = 'ghp_' + 'aB3dE5fG7hJ9kL1mN2pQ4rS6tU8vW0xY2zA4'
big = 'x' * 5000
png = bytes.fromhex('89504e470d0a1a0a') + os.urandom(300 * 1024)
c = db()
now = int(time.time() * 1000) - 60000
seed = [('text', 'alpha', 'text/plain', b'alpha'), ('text', 'beta', 'text/plain', b'beta'),
        ('text', secret, 'text/plain', secret.encode()), ('text', big[:280], 'text/plain', big.encode()),
        ('image', 'Image 300 KB', 'image/png', png), ('link', 'https://example.com/a', 'text/uri-list', b'https://example.com/a')]
ids = {}
for i, (t, prev, mime, content) in enumerate(seed):
    cur = c.execute('INSERT INTO clips(content_type, content, mime, content_hash, preview, source_app, created_at) '
                    'VALUES (?,?,?,?,?,?,?)', (t, content, mime, hashlib.sha256(content).hexdigest(), prev, None, now + i * 1000))
    ids[prev] = cur.lastrowid
c.commit()
c.close()

# 1. pair --------------------------------------------------------------------
cmd('pair')
qr_path = os.path.join(a.dir, 'qr.json')
for _ in range(50):
    if os.path.exists(qr_path): break
    time.sleep(0.1)
qr = json.load(open(qr_path))
types = {k: type(v).__name__ for k, v in qr.items()}
say(list(qr) == ['v', 'device_id', 'name', 'host', 'port', 'psk', 'pubkey', 'ts', 'qr_id'] and qr['v'] == 1 and qr['port'] == 43117
    and len(base64.b64decode(qr['psk'])) == 32 and len(base64.b64decode(qr['pubkey'])) == 32 and len(qr['qr_id']) == 32,
    f'1 pair: QR fields in order, types {types}')
tr = phone('--qr', qr_path, listen=3)
say(acked(tr), '1 pair: ACK {ref_id} for the HELLO')
backfill = [m['payload']['preview'] for m in got(tr, 'CLIP_NEW')]
want = ['alpha', 'beta', secret, 'https://example.com/a'] if E else ['alpha', 'beta', 'https://example.com/a']
say(backfill == want, f'1 pair: backfill {[b[:12] for b in backfill]}', None if E else 'Call 6: the secret never syncs')
hashes_ok = all(m['payload']['hash'] == m['payload'].get('content_sha256') for m in got(tr, 'CLIP_NEW'))
say(hashes_ok, '1 pair: each CLIP_NEW inlined, hash = sha256 of the content')
row = db().execute("SELECT device_os, app_version, length(pubkey) AS k FROM paired_devices WHERE device_id='phone-1'").fetchone()
note(f'1 pair: paired row os={row["device_os"]!r} app={row["app_version"]!r} pubkey={row["k"]}')
if not E:
    say(row['device_os'] == 'Android 15', '1 pair: os recorded at pairing', 'Call 5')

# 2. clip in -----------------------------------------------------------------
tr = phone('--text', 'from-phone-1', listen=1.5)
r = db().execute("SELECT source_device_id, source_device_name FROM clips WHERE preview='from-phone-1'").fetchone()
say(r is not None and tuple(r) == ('phone-1', 'Pixel 8'), f'2 clip in: stored, from phone-1 / Pixel 8 ({tuple(r) if r else None})')
if not E:
    clip = subprocess.run(['xclip', '-selection', 'clipboard', '-o'], capture_output=True, text=True, timeout=3).stdout
    say(clip != 'from-phone-1', "2 clip in: it isn't put on the clipboard")

# 3. clip out ----------------------------------------------------------------
p = phone(listen=5, background=True)
time.sleep(1.5)
capture('gamma')
capture('sk_live_' + 'Zr8qLk2mN5pW7xV3cT9yB4aQ')
tr = lines_of(p)
out = [m['payload']['preview'] for m in got(tr, 'CLIP_NEW')]
say('gamma' in out, '3 clip out: a capture goes as CLIP_NEW')
leaked = any(o.startswith('sk_live_') for o in out)
say(leaked if E else not leaked, f'3 clip out: the secret {"is" if leaked else "is not"} sent', None if E else 'Call 6')

# 4. send ----------------------------------------------------------------------
p = phone(listen=6, background=True)
time.sleep(1.5)
cmd(f"send {ids[big[:280]]} phone-1")
time.sleep(1)
cmd(f"send {ids['Image 300 KB']} phone-1")
tr = lines_of(p)
full = [m for m in got(tr, 'CLIP_NEW') if m['payload'].get('content_inline') == '<5000 bytes>']
say(len(full) == 1, '4 send: a 5000-byte text arrives in full')
files = [m for m in tr if m.get('event') == 'file']
chunks = len(got(tr, 'FILE_CHUNK'))
say(len(files) == 1 and files[0]['ok'] and files[0]['size'] == len(png),
    f'4 send: the PNG: OFFER, ACCEPT, {chunks} CHUNKs, DONE, size and sha256 checked')

# 5. file in -------------------------------------------------------------------
pngf = os.path.join(a.dir, 'in.png'); open(pngf, 'wb').write(bytes.fromhex('89504e470d0a1a0a') + os.urandom(300 * 1024))
before = db().execute("SELECT count(*) FROM clips WHERE content_type='image'").fetchone()[0]
tr = phone('--file', pngf, listen=3)
after = db().execute("SELECT count(*) FROM clips WHERE content_type='image'").fetchone()[0]
say(after == before + 1, '5 file in: a 300 KB PNG becomes an image clip')
tr = phone('--offer-size', str(11 * 1024 * 1024), listen=2)
cancel = [m['payload'] for m in got(tr, 'FILE_CANCEL')]
say(any(c.get('reason') == 'too_large' for c in cancel), f'5 file in: an 11 MiB offer gets FILE_CANCEL too_large')
pngb = os.path.join(a.dir, 'bad.png'); open(pngb, 'wb').write(bytes.fromhex('89504e470d0a1a0a') + os.urandom(64 * 1024))
before = db().execute('SELECT count(*) FROM clips').fetchone()[0]
tr = phone('--file', pngb, '--bad-hash', listen=2.5)
after = db().execute('SELECT count(*) FROM clips').fetchone()[0]
say(after == before, '5 file in: a wrong-hash file makes no clip')
note(f'5 file in: the phone was told: {[m["type"] for m in got(tr) if m["type"].startswith("FILE")]}')

# 6. reconnect ----------------------------------------------------------------
tr = phone('--hello', '040', listen=1.5)
say(acked(tr), "6 reconnect: phone 0.4.0's HELLO → ACK")
os_ = db().execute("SELECT device_os FROM paired_devices WHERE device_id='phone-1'").fetchone()[0]
say(os_ == 'Android 15', f'6 reconnect: device_os {os_!r}')
tr = phone('--hello', '031', listen=1.5)
say(acked(tr), "6 reconnect: phone 0.3.1's HELLO → ACK")
os2 = db().execute("SELECT device_os FROM paired_devices WHERE device_id='phone-1'").fetchone()[0]
say(os2 == 'Android 15', f'6 reconnect: 0.3.1 keeps device_os ({os2!r})')
for kind in ('badsig', 'skew', 'nosig'):
    tr = phone('--hello', kind, listen=1.5)
    ack = acked(tr)
    closed = any(m.get('event') == 'closed' and m.get('code') not in (1000,) for m in tr)
    if E:
        note(f'6 reconnect: {kind}: ACK={ack} closed_by_desktop={closed}')
        if kind != 'nosig': say(not ack, f'6 reconnect: {kind} → no ACK')
    else:
        say(not ack and closed, f'6 reconnect: {kind} → no ACK, the socket closed', 'Call 5')

# 7. outbox --------------------------------------------------------------------
cmd(f"send {ids['alpha']} phone-1")
time.sleep(1)
n = db().execute("SELECT count(*) FROM outbox WHERE target_device_id='phone-1'").fetchone()[0]
say(n == 1, f'7 outbox: a send while the phone is away leaves an outbox row ({n})')
tr = phone(listen=3)
order = [m['type'] for m in got(tr)]
alpha_at = [i for i, m in enumerate(got(tr)) if m['type'] == 'CLIP_NEW' and m['payload']['preview'] == 'alpha']
say(order[:1] == ['ACK'] and len(alpha_at) >= 1, f'7 outbox: after reconnect: {order[:8]}')
n = db().execute("SELECT count(*) FROM outbox WHERE target_device_id='phone-1'").fetchone()[0]
say(n == 0, '7 outbox: emptied')

# 8. code reuse ------------------------------------------------------------------
tr = phone('--qr', qr_path, '--id', 'phone-2', '--name', 'Tab', state='phone2', listen=1.5)
say(not acked(tr), '8 code reuse: a second phone with the used QR → no ACK')
rows = [r[0] for r in db().execute('SELECT device_id FROM paired_devices ORDER BY device_id')]
if E:
    note(f'8 code reuse: paired rows after it: {rows} (v0.4.2 "heals" a keyed row to the stranger\'s id)')
else:
    say(rows == ['phone-1'], f'8 code reuse: phone-1\'s row is untouched ({rows})', 'Call 5: only keyless legacy rows heal')
os.remove(qr_path)
cmd('pair')
for _ in range(50):
    if os.path.exists(qr_path): break
    time.sleep(0.1)
def psk_of(dev):
    r = db().execute('SELECT psk FROM paired_devices WHERE device_id=?', (dev,)).fetchone()
    return r[0] if r else None
psk_before = psk_of('phone-1') or psk_of('phone-2')
tr = phone(listen=1.5)
psk_after = psk_of('phone-1')
kept = psk_before == psk_after
if E:
    note(f'8 code reuse: a paired phone reconnecting while a code waits: ACK={acked(tr)} psk_kept={kept}')
else:
    say(acked(tr) and kept, '8 code reuse: a paired phone reconnects as itself while a code waits', 'Call 5')
tr = phone(listen=1.5)
say(acked(tr) if not E else True, f'8 code reuse: and again afterwards: ACK={acked(tr)}')
if not a.quick:
    time.sleep(61)
    tr = phone('--qr', qr_path, '--id', 'phone-3', '--name', 'Old', state='phone3', listen=1.5)
    say(not acked(tr), '8 code reuse: the code at 61 s → no ACK')

# 9. theme ------------------------------------------------------------------------
p = phone(listen=3, background=True)
time.sleep(1.2)
cmd('theme')
tr = lines_of(p)
th = [m['payload'] for m in got(tr, 'THEME')]
say(any('mode' in t for t in th), f'9 theme: THEME {th[-1] if th else None}')

# 10. mDNS ------------------------------------------------------------------------
if E:
    logtext = open(a.log, errors='replace').read()
    pub = [l for l in logtext.splitlines() if 'mdns publish' in l]
    note(f'10 mdns: {pub[-1] if pub else "nothing published"}')
    say(bool(pub) and '"port":43117' in pub[-1] and 'device_id' in pub[-1] and 'version' in pub[-1],
        '10 mdns: _clippy._tcp on 43117 with device_id and version')
else:
    pub = [l for l in open(a.avahi_log, errors='replace').read().splitlines() if 'fake-avahi: AddService' in l]
    note(f'10 mdns: {pub[-1] if pub else "nothing published"}')
    svc = json.loads(pub[-1].split('AddService ', 1)[1]) if pub else {}
    say(svc.get('type') == '_clippy._tcp' and svc.get('port') == 43117 and any(t.startswith('device_id=') for t in svc.get('txt', []))
        and any(t.startswith('version=') for t in svc.get('txt', [])), '10 mdns: _clippy._tcp on 43117 with device_id and version, through Avahi', 'Call 1')

# 11. unpair ------------------------------------------------------------------------
tr = phone('--unpair', listen=1.5)
time.sleep(0.5)
n = db().execute("SELECT count(*) FROM paired_devices WHERE device_id='phone-1'").fetchone()[0]
say(n == 0, '11 unpair: UNPAIR from the phone deletes its row')

print(f'sync ({a.host}): ' + ('PASS' if not fails else f'FAIL ({fails})'), flush=True)
sys.exit(1 if fails else 0)
