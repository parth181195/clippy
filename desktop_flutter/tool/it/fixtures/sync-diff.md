# The wire, v0.4.2 vs 0.5 (tool/it/sync.sh)

`sync-electron-v0.4.2.txt` is v0.4.2's own sync code; `sync-flutter.txt` is the 0.5 release build, both against
the same fake phone in a private network. Every difference is one of plan 5's Calls:

| Step | v0.4.2 | 0.5 | Why |
|---|---|---|---|
| 1 backfill | includes the `ghp_` token | skips it | Call 6: one never-sync rule |
| 1 pairing | `device_os` and `app_version` empty | recorded at pairing | Call 5 |
| 2 clip in | (no clipboard in the Node host) | not put on the clipboard | P11-13 |
| 3 clip out | the `sk_live_` capture is sent | not sent | Call 6 |
| 6 refusals | bad signature and skew: no ACK, socket left open; no signature with a stored key: ACK | all three refused, socket closed | Call 5 |
| 7 reconnect | ACK, then CLIP_NEW ×7 (the queued clip twice) | ACK, THEME, CLIP_NEW ×5 (once) | Call 9 (THEME after HELLO); Task 7 (the drain skips what the backfill carried) |
| 8 a used code | a stranger's HELLO renames phone-1's row to its id | the row is untouched | Call 5: only keyless legacy rows heal |
| 8 a code waits | the paired phone's PSK is replaced by the code's | it reconnects as itself | Call 5 |
| 9 THEME | the host's fixed `dark` / `#FF6B6B` | the resolved theme (`light` in the isolated session) and no accent for Bone | Call 9 |
| 10 mDNS | bonjour-service, `version=0.4.2` | Avahi (`_clippy._tcp`), `version=0.5.0` | Call 1 |

## After plan 5's final review (not in the transcript; tested in `test/sync/`)

The fix pass (6055db3, e0d308a) changed behaviour the fake phone's steps don't provoke. The v0.4.2 column is what
the review found in its code, or "not measured":

| Case | v0.4.2 | 0.5 | Why | Test |
|---|---|---|---|---|
| A request that isn't an upgrade, or an odd one | `ws` behind Node's HTTP server (not measured) | 404 for a plain request, 400 for anything odd; at most 8 KiB of head, within 10 s of connecting | review C1 | `server_test.dart` "before the upgrade" |
| Many silent connections from one host | not measured | 4 waiting per host, 32 in all; the 5th from a host gets 503 | review C1, M1 | the same |
| The phone back on a new socket before the old one times out | not measured | the newer replaces the older: its in-flight sends go to the outbox ahead of the new drain | review I1 | `delivery_test.dart` "a quick reconnect" |
| A recorded HELLO sent again | accepted: nothing remembers nonces (the review) | closed with 1008; the real session stays | review I2 | `delivery_test.dart` "a replayed HELLO" |
| A file whose phone goes mid-way | not measured | back in the outbox, offered again on reconnect | review M3, Call 7 | `transfers_test.dart` "offered again" |
| An incoming clip whose `from` names another phone | stored as from the phone `from` names (the review) | stored as from the session's phone | review M9 | `clipboard_sync_test.dart` "incoming" |
