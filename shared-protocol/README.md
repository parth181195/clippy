# Clippy LAN protocol, v1

The wire between the Clippy desktop and the Clippy Android app, as v0.4.2 and 0.5 speak it, byte for byte.

**Implementations:**
- **Desktop 0.5 (Flutter):** `desktop_flutter/lib/sync/`.
- **Desktop 0.4.x (Electron):** `desktop/electron/sync/`.
- **Phone 0.3.1 and 0.4.0:** `mobile/lib/services/` (`sync_service.dart`, `crypto_service.dart`, `file_transfer_service.dart`, `mdns_discovery.dart`).

**Proof:** `desktop_flutter/tool/it/sync.sh` replays the same steps against v0.4.2's own sync code and against 0.5, with a fake phone ported from `mobile/`. The transcripts and their differences are in `desktop_flutter/tool/it/fixtures/`.

## Transport

- WebSocket text frames on TCP 43117. The desktop listens on `0.0.0.0` only while a phone is paired or a pairing code waits.
- Any path. No subprotocol. **No permessage-deflate:** the desktop declines it, though the phone offers it.
- Binary frames are ignored.

## Frame

```
nonce  = randombytes(24)
frame  = base64(nonce ‖ crypto_secretbox_easy(utf8(json(envelope)), nonce, psk))   # standard, padded
```

- **PSK:** 32 bytes, one per paired phone.
- **No plaintext header.** The receiver tries the first frame of a connection against the waiting code's PSK, then each phone's.

## Envelope

```json
{"type": "…", "id": "<uuid v4>", "ts": 1735000000000, "plugin": "core" | "clipboard" | "file_transfer",
 "payload": {…}, "from": {"device_id": "…", "name": "…"}}
```

- **Key order:** as written above.
- **`ts`:** epoch ms. Read any JSON number.
- **`from`:** the phone stamps it on everything. The desktop never sends it.

## Pairing

**The QR** is JSON in this key order: `{v: 1, device_id, name, host, port: 43117, psk, pubkey, ts, qr_id}`.
- `psk` and `pubkey` are standard base64.
- `qr_id` is 32 hex characters.
- A code is valid for 60 000 ms from `ts`, and only once.

**What each version puts in it:**
- **0.5:** `device_id` and `pubkey` are the desktop's own identity (`clippy-desktop-` + 16 hex). `host` is the default route's interface address.
- **0.4.2:** a fresh random pair in every QR.

**The short code** is the PSK in lower-case base32 (`a–z2–7`, no padding): 52 characters in 13 groups of 4, joined by `-`. No phone version has anywhere to enter it, and 0.5 doesn't show it.

**HELLO** (phone → desktop, `core`):
- Payload: `{device_id, name, version, pubkey, nonce, signature}`.
- `nonce` is 16 random bytes, base64.
- `signature` is ed25519, detached, over UTF-8 `"<device_id>|<env.ts>|<nonce as sent>"`.
- Phone 0.4.0 adds `app_version` and `os` (e.g. "Android 15").

**Rules on the desktop (0.5):**
- **Pairing:** only a connection opened with the waiting code's key pairs. The HELLO's signature isn't checked then: the QR's PSK is the proof.
- **Reconnecting:**
  - the HELLO must name the phone its PSK belongs to;
  - once a 32-byte pubkey is stored, a valid signature within ±300 000 ms of `env.ts` is required;
  - only a keyless legacy row (v0.1's `clippy-phone`) takes a HELLO's new id.
- **Refusals:** a refused HELLO gets no ACK, and the socket is closed with 1008.

**ACK** (`core`): `{ref_id: <the HELLO's id>}`, to that phone only. Phones don't wait for it.

## After a HELLO

The desktop sends, in this order:
1. ACK;
2. THEME;
3. **the backfill:** up to 50 of the newest text-shaped clips of 4096 bytes or less that may sync, oldest first, to that phone only;
4. that phone's outbox, oldest first.

`SYNC_REQUEST` (`core`, `{}`) asks for the backfill again.

## Clips

**`CLIP_NEW`** (`clipboard`): `{kind, mime, preview, hash, content_inline?}`.
- `kind` is text, link, code, color or emoji.
- `preview` is at most 280 UTF-16 units.
- `hash` is the sha256 hex of the content.
- `content_inline` is base64.

**Auto-sync** (each new capture):
- Content of 4096 bytes or less is inlined.
- Above that, a preview-only CLIP_NEW is sent; phones drop it.
- Send to phone inlines any size.

**The phone's `hash`** is a 31-polynomial, so the desktop ignores an incoming `hash` and hashes the bytes itself.

**Never sent:**
- 2FA codes;
- secret-looking text (the desktop's masked clips);
- anything not captured;
- images and files, unless sent on purpose.

## THEME

`core`, desktop → phone: `{mode: "dark" | "light" | "oled", accent: "#RRGGBB" | null}`.
- The phone reads any other mode as dark, and a null or bad accent as "keep mine".
- 0.5 sends it after each HELLO and whenever the resolved theme or accent changes.

## UNPAIR

`core`, `{}`, either way.
- **From a phone:** the desktop forgets the phone that session belongs to.
- **From the desktop:** phones ignore it.

## Files

| Message | Payload |
|---|---|
| `FILE_OFFER` | `{transfer_id: "<ms hex>-<sha256 hex[0:12]>", name, mime, kind: "image" \| "file", size, hash, chunk_count, chunk_size: 32768}` |
| `FILE_ACCEPT` | `{transfer_id, start_chunk}` |
| `FILE_CHUNK` | `{transfer_id, chunk_index, data}` (base64 of up to 32 768 bytes) |
| `FILE_DONE` | `{transfer_id, ok: true}` |
| `FILE_CANCEL` | `{transfer_id, reason}`: `too_large`, `user_cancelled`, or (0.5) `invalid` |

- **Size:** at most 10 485 760 bytes, both ways.
- **Checks:** the receiver checks the size and the sha256 before keeping anything.
- **0.5 also checks:** `chunk_count == ceil(size / chunk_size)`, the kind, and chunk indices, before accepting.

## Discovery

mDNS `_clippy._tcp`, port 43117, TXT `device_id=…` and `version=…`.
- **The instance name:** the first paired phone's name, else `clippy-desktop`.
- **Who publishes:** 0.5 publishes through Avahi; v0.4.2 used its own responder.
- **The phone:** queries only after two failed reconnects, to find a changed address.

## Defined but unused

`CLIP_REQUEST` and `CLIP_LIST`.
