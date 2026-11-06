#!/usr/bin/env bash
# Run inside tool/it/session.sh: two-factor codes end to end in the release
# build, against a gnome-keyring started inside the isolated session (never
# the owner's). The test-only --codes-probe imports a plain Ente export,
# decrypts an encrypted one (libsodium) and pastes the first code, as Enter in
# Codes would. Checks: the keyring item v0.4.2 uses (P09-23), v11 secrets that
# its password decrypts (openssl, as Chromium's os_crypt), the paste chord, the
# code on the clipboard but never in history (P09-06, P09-07), and the
# clipboard cleared 30 s later (P09-08).
set -u
fail=0
ok() { echo "OK   $1"; }
bad() { echo "FAIL $1"; fail=1; }
waitfor() { for _ in $(seq 1 "$2"); do eval "$1" && return 0; sleep 0.25; done; return 1; }
ROOT=$(cd "$IT/../.." && pwd)

# A login keyring (a throwaway password; an empty one creates none), in the
# session's own XDG_DATA_HOME.
printf 'it-only' | gnome-keyring-daemon --foreground --unlock --components=secrets >"$T/keyring.log" 2>&1 &
KEYRING=$!
has_secrets() {
  gdbus call --session --dest org.freedesktop.DBus --object-path /org/freedesktop/DBus \
    --method org.freedesktop.DBus.NameHasOwner org.freedesktop.secrets 2>/dev/null | grep -q true
}
waitfor has_secrets 40 && ok 'gnome-keyring is up inside the session' || bad 'gnome-keyring is up inside the session'

mkdir -p "$T/probe"
cat >"$T/probe/ente-plain.txt" <<'TXT'
otpauth://totp/Proton:me@proton.me?secret=JBSWY3DPEHPK3PXP&issuer=Proton
otpauth://totp/GitHub:octocat?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&issuer=GitHub&algorithm=SHA1&digits=6&period=30
otpauth://totp/Old:x?secret=MZXW6YTBOI&issuer=Old&codeDisplay=%7B%22trashed%22%3Atrue%7D
TXT
cp "$ROOT/test/codes/fixtures/ente-encrypted.json" "$T/probe/"
printf 'correct horse' >"$T/probe/password.txt"

echo "0 0 2560 1440" >"$T/answer"
gjs -m "$IT/fake-shell.js" "$T/answer" >"$T/fake.log" 2>&1 &
FAKE=$!
"$APP" --hidden --codes-probe "$T/probe" >"$T/app.log" 2>&1 &
APP_PID=$!
if ! waitfor 'grep -q "\[probe\] pasted" "$T/app.log"' 120; then
  bad 'the probe ran'
  grep -E '\[(codes|probe)\]|Error|Exception' "$T/app.log" | head -20 | sed 's/^/     /'
  tail -5 "$T/keyring.log" | sed 's/^/     keyring: /'
fi
PASTED_AT=$(date +%s)
sleep 1
CLIP=$(timeout 2 xclip -selection clipboard -o 2>/dev/null)

grep -q '\[probe\] keyring gnome_libsecret' "$T/app.log" && ok 'Safe storage found the Secret Service' \
  || bad "Safe storage found the Secret Service ($(grep '\[probe\] keyring' "$T/app.log"))"
grep -q '\[probe\] imported 2 of 2' "$T/app.log" && ok 'plain export: 2 codes imported, the trashed one skipped' \
  || bad "plain export imported ($(grep '\[probe\] imported' "$T/app.log"))"
grep -q '\[probe\] decrypted 2' "$T/app.log" && ok 'encrypted export decrypted in the release build (libsodium)' \
  || bad "encrypted export decrypted ($(grep '\[probe\] decrypt' "$T/app.log"))"
grep -q 'PasteChord false' "$T/fake.log" && ok 'Enter on a code asks the shell for the paste chord' \
  || bad 'Enter on a code asks the shell for the paste chord'

# The keyring item, read as any libsecret client would.
cat >"$T/ss.js" <<'JS'
import Secret from 'gi://Secret';
const svc = Secret.Service.get_sync(Secret.ServiceFlags.OPEN_SESSION | Secret.ServiceFlags.LOAD_COLLECTIONS, null);
const items = svc.search_sync(null, {application: 'clippy'}, Secret.SearchFlags.ALL | Secret.SearchFlags.LOAD_SECRETS, null);
print(JSON.stringify(items.map(i => ({label: i.get_label(), attrs: i.get_attributes(), secret: i.get_secret()?.get_text()}))));
JS
gjs -m "$T/ss.js" >"$T/ss.json" 2>"$T/ss.err"

python3 - "$CLIPPY_DB" "$T/ss.json" "$CLIP" "$PASTED_AT" <<'PY'
import base64, hashlib, hmac, json, sqlite3, struct, subprocess, sys
db_path, ss_path, clip, pasted_at = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
fail = 0
def check(ok, what):
    global fail
    print(("OK   " if ok else "FAIL ") + what)
    fail |= not ok
try:
    items = json.load(open(ss_path))
except Exception as e:
    items = []
    print('     (keyring read failed: %s)' % e)
check(len(items) == 1, f'one keyring item for application=clippy (found {len(items)})')
item = items[0] if items else {'attrs': {}, 'label': None, 'secret': None}
check(item['attrs'].get('xdg:schema') == 'chrome_libsecret_os_crypt_password_v2',
      "its schema is v0.4.2's chrome_libsecret_os_crypt_password_v2")
check(item['label'] == 'clippy Safe Storage', f"labelled as Electron does ({item['label']!r})")

db = sqlite3.connect(db_path)
rows = db.execute('SELECT issuer, secret_enc FROM otp_codes ORDER BY pinned DESC, position').fetchall()
check([r[0] for r in rows] == ['Proton', 'GitHub'], f'stored codes {[r[0] for r in rows]}')
check(bool(rows) and all(bytes(r[1])[:3] == b'v11' for r in rows), 'every secret is a v11 blob')
plain = None
if rows and item['secret']:
    key = hashlib.pbkdf2_hmac('sha1', item['secret'].encode(), b'saltysalt', 1, 16)
    out = subprocess.run(['openssl', 'enc', '-d', '-aes-128-cbc', '-K', key.hex(), '-iv', '20' * 16],
                         input=bytes(rows[0][1])[3:], capture_output=True)
    plain = out.stdout.decode(errors='replace') if out.returncode == 0 else None
check(plain == 'JBSWY3DPEHPK3PXP', "the keyring's password decrypts it as Chromium's os_crypt would")

def totp(secret, t):
    k = base64.b32decode(secret)
    h = hmac.new(k, struct.pack('>Q', t // 30), hashlib.sha1).digest()
    o = h[-1] & 15
    return '%06d' % ((struct.unpack('>I', h[o:o + 4])[0] & 0x7fffffff) % 1000000)
near = {totp('JBSWY3DPEHPK3PXP', pasted_at + d) for d in (-30, -15, 0)}
check(clip in near, f'the first code is on the clipboard ({len(clip)} characters)')
n = db.execute('SELECT count(*) FROM clips').fetchone()[0]
check(n == 0 and not any(c in near for (c,) in db.execute('SELECT preview FROM clips')),
      f'the code never became a clip ({n} clips)')
sys.exit(fail)
PY
[ $? = 0 ] || fail=1

# Clear after paste (P09-08): 30 s after the paste the clipboard is empty.
left=$(( PASTED_AT + 32 - $(date +%s) ))
[ "$left" -gt 0 ] && sleep "$left"
[ -z "$(timeout 2 xclip -selection clipboard -o 2>/dev/null)" ] && ok 'the clipboard is cleared 30 s after the paste' \
  || bad 'the clipboard is cleared 30 s after the paste'
grep -c '\[capture\] emitted' "$T/app.log" | grep -qx 0 && ok 'neither the code nor the clear was captured' \
  || bad "neither the code nor the clear was captured ($(grep -c '\[capture\] emitted' "$T/app.log") emits)"
# OpenCodes (the open-codes chord's command) shows the panel on Codes (P09-02).
gdbus call --session --dest io.clippy.App --object-path /io/clippy/App --method io.clippy.App.OpenCodes >/dev/null 2>&1
waitfor 'grep -q "\[codes\] open" "$T/app.log" && grep -q "\[reanchor\]" "$T/app.log"' 40 \
  && ok 'D-Bus OpenCodes shows the panel on Codes' || bad 'D-Bus OpenCodes shows the panel on Codes'
grep -E 'JBSWY3DPEHPK3PXP|GEZDGNBVGY3TQ' "$T/app.log" >/dev/null && bad 'a secret reached the log' || ok 'no secret in the log'

kill "$APP_PID" "$FAKE" "$KEYRING" 2>/dev/null
wait "$APP_PID" "$FAKE" "$KEYRING" 2>/dev/null
echo "codes.sh: $([ $fail = 0 ] && echo PASS || echo FAIL)"
exit $fail
