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
