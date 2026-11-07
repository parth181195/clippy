#!/usr/bin/env bash
# Run inside tool/it/session.sh: the upgrade from a real v0.4.2 profile, and
# back (spec §5.2, §8; plan 7 Task 9). v0.4.2's own compiled code (desktop/
# at tag v0.4.2) makes the profile with real safeStorage against a throwaway
# gnome-keyring inside the session; the 0.5 build opens it (--upgrade-probe),
# its codes are checked against Python's RFC 6238, it adds a code, and v0.4.2
# reads all of them back. Never the owner's profile or keyring.
set -u
fail=0
ok() { echo "OK   $1"; }
bad() { echo "FAIL $1"; fail=1; }
REPO=$(cd "$IT/../../.." && pwd)
DESKTOP="$REPO/desktop"
E="$DESKTOP/node_modules/electron/dist/electron"
git -C "$REPO" diff --quiet v0.4.2 -- desktop/electron || { echo "desktop/electron differs from v0.4.2" >&2; exit 2; }
[ -f "$DESKTOP/dist-electron/codes.js" ] && [ -x "$E" ] || { echo "no v0.4.2 build in desktop/ (dist-electron, electron)" >&2; exit 2; }

printf 'it-only' | gnome-keyring-daemon --foreground --unlock --components=secrets >"$T/keyring.log" 2>&1 &
KEYRING=$!
# NameHasOwner, not a call to it: a call could D-Bus-activate a second, locked keyring.
for _ in $(seq 1 40); do
  gdbus call --session --dest org.freedesktop.DBus --object-path /org/freedesktop/DBus \
    --method org.freedesktop.DBus.NameHasOwner org.freedesktop.secrets 2>/dev/null | grep -q true && break
  sleep 0.25
done

U="$T/up"; mkdir -p "$U" "$T/v042app"
python3 -c "from PIL import Image; Image.new('RGB', (64, 40), (200, 80, 40)).save('$U/img.png')"
cat >"$U/codes.json" <<'JSON'
[{"issuer": "Acme", "account": "me@acme.test", "secret": "JBSWY3DPEHPK3PXP", "kind": "totp", "algorithm": "SHA1", "digits": 6, "period": 30},
 {"issuer": "Bank", "account": "me", "secret": "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ", "kind": "totp", "algorithm": "SHA256", "digits": 8, "period": 30}]
JSON
echo '{"issuer": "Added in 0.5", "account": "later", "secret": "MFRGGZDFMZTWQ2LK"}' >"$U/add.json"
cp "$IT/make_v042_profile.cjs" "$T/v042app/main.cjs"
echo '{"name": "clippy", "version": "0.4.2", "main": "main.cjs"}' >"$T/v042app/package.json"
v042() { timeout 60 "$E" "$T/v042app" --no-sandbox --disable-gpu --password-store=gnome-libsecret "$1" "$DESKTOP" "$CLIPPY_DB" "$U/$2" >>"$T/electron.log" 2>&1; }

v042 make v042-make.json
"$APP" --hidden --upgrade-probe "$U" >"$T/app.log" 2>&1 &
APP_PID=$!
for _ in $(seq 1 80); do grep -q '\[probe\] done' "$T/app.log" && break; sleep 0.25; done
kill "$APP_PID" 2>/dev/null; wait "$APP_PID" 2>/dev/null
v042 read v042-read.json

python3 -I - "$U" <<'PY' || fail=1
import base64, hashlib, hmac, json, os, struct, sys
u = sys.argv[1]
secrets = {c['issuer']: (c['secret'], c['algorithm'], c['digits']) for c in json.load(open(f'{u}/codes.json'))}
add = json.load(open(f'{u}/add.json'))
secrets[add['issuer']] = (add['secret'], 'SHA1', 6)
def totp(issuer, at_ms):
    s, alg, digits = secrets[issuer]
    key = base64.b32decode(s + '=' * (-len(s) % 8))
    mac = hmac.new(key, struct.pack('>Q', at_ms // 1000 // 30), getattr(hashlib, alg.lower())).digest()
    o = mac[-1] & 15
    return str((struct.unpack('>I', mac[o:o + 4])[0] & 0x7fffffff) % 10 ** digits).zfill(digits)
fail = 0
def check(ok, what):
    global fail
    print(('OK   ' if ok else 'FAIL ') + what)
    fail |= not ok
def load(name):
    try:
        return json.load(open(f'{u}/{name}'))
    except Exception as e:
        return {'error': f'{name}: {e}'}
make, flutter, back = load('v042-make.json'), load('flutter.json'), load('v042-read.json')
for name, r in [('v0.4.2 make', make), ('v0.4.2 read', back)]:
    if 'error' in r: check(False, f"{name}: {r['error'][:300]}")
check(make.get('storage', {}).get('backend') == 'gnome_libsecret', f"v0.4.2 stores codes in the keyring ({make.get('storage')})")
check(all(a.get('ok') for a in make.get('added', [])) and len(make.get('added', [])) == 2, f"v0.4.2 added both codes ({make.get('added')})")
check(flutter.get('keyring') == 'gnome_libsecret', f"0.5 opens v0.4.2's keyring item ({flutter.get('keyring')})")
got = (flutter.get('clips'), flutter.get('favourites'), flutter.get('pinned'), flutter.get('images'))
check(got == (3, 1, 1, 1), f'0.5 keeps every clip, the favourite, the pin and the image {got}')
check(flutter.get('paired') == ['phone-1'], f"0.5 keeps the pairing {flutter.get('paired')}")
for name, r in [('v0.4.2 (made)', make), ('0.5 (upgraded)', flutter), ('v0.4.2 (downgraded)', back)]:
    codes = r.get('codes', [])
    want = sorted(secrets) if r is back else sorted(k for k in secrets if k != add['issuer'])
    check(sorted(c['issuer'] for c in codes) == want, f'{name}: the codes {sorted(c["issuer"] for c in codes)}')
    for c in codes:
        check(c.get('code') == totp(c['issuer'], r['at']), f"{name}: {c['issuer']} generates today's code")
print('upgrade.sh: ' + ('FAIL' if fail else 'PASS'))
sys.exit(fail)
PY
[ "$fail" = 0 ] || { echo "--- app"; grep -E '\[(probe|codes)\]' "$T/app.log" | tail -5; echo "--- electron"; tail -5 "$T/electron.log"; }
kill "$KEYRING" 2>/dev/null
exit "$fail"
