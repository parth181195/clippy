# Flutter desktop M5: pairing, sync and file transfer — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The Flutter app pairs, syncs and transfers files with the unchanged Android app (0.3.1 and `mobile/` 0.4.0), speaking v0.4.2's wire byte for byte:
- the Pair view, Settings → Devices, the footer's sync caption and the transfers pane;
- text auto-sync both ways, history backfill, Send to phone, the outbox;
- a visible "didn't reach the phone" state with Retry;
- secrets and 2FA codes never sync.

**Architecture:**
- **`lib/sync/`** holds the desktop side, ported from `desktop/electron/sync/`:
  - the frame crypto and envelope;
  - the server;
  - pairing;
  - clipboard sync, the outbox and the delivery log;
  - file transfer;
  - the mDNS advertiser.

  `SyncService` (a `ChangeNotifier`) is what the panel and Settings read.
- **The server runs only while a phone is paired or a pairing code waits**, as in v0.4.2. With no phone, M5 adds nothing to the idle path.
- **libsodium** comes through the FFI binding M4 started. It moves to `lib/native/` so sync and the test tools share it.
- **The wire is proven first against Electron v0.4.2's own sync code**, with a Dart "fake phone" ported from `mobile/`, in a private network namespace. Then the same script runs against the Flutter build.

**Tech Stack:** Flutter 3.41 Linux, `dart:io` (`HttpServer`, `WebSocket`), `dart:ffi` (libsodium), `dbus` (Avahi on the system bus), `sqlite3`, `qr` (new: QR encoding).

**Spec:**
- `docs/superpowers/specs/2026-11-05-flutter-desktop-design.md`: §5.4 (sync), §5.5 (memory), §8 (protocol verification), §10 ("a visible 'didn't reach the phone' state with retry", "masked secrets never sync");
- the inventory's Part 11, Part 12, P14-13 and P04-15;
- brief §4A states 8 and 9, §4B Devices, §4C Pairing;
- design extract §3.4 (sync caption), §3.3 Spotlight S12 (the Phone row), §3.10 S11 (transfers) and S15 (toasts).
- The Pair view and Devices have no design frame. They are designed here, in v2's language (plan 2a's ruling).
- **The wire's sources:** `desktop/electron/sync/`, `db.ts` and `device-identity.ts` at `v0.4.2`, and `mobile/lib/services/`. `shared-protocol/README.md` is stale (Tauri paths, token-based FILE_*, an unsigned HELLO); Task 13 rewrites it to the table below.

## Global Constraints

Plan 3's Global Constraints apply unchanged, plus:
- **The wire is fixed** (spec §3). Everything in the table below stays as it is. Behaviour changes only where a Call says so, and never in a byte on the wire.
- **Network isolation.**
  - Unit tests bind `127.0.0.1` on port 0.
  - Anything that binds 43117 or talks to Avahi runs only under `tool/it/netns.sh` (Task 2): a private network namespace, plus a private system bus in `DBUS_SYSTEM_BUS_ADDRESS`.
  - Nothing ever runs on the real LAN, against the owner's Avahi, or near a live Clippy's port. The owner's phone must never see a test desktop.
- **Secrets never sync:**
  - no file under `lib/sync/` imports `lib/codes/`;
  - every clip that leaves passes `syncable()` (Task 3);
  - logs carry device ids, names and clip ids, never a PSK, a private key, the QR, a short code or clip content.
- **Keys stay where v0.4.2 keeps them:** the PSK and phone pubkeys in `paired_devices`, the identity in `device_identity`, as plain BLOBs. None of it is in safeStorage (spec §5.2 asked; checked: none is).
- **Memory:**
  - The server, its sessions, the system-bus connection, libsodium and the QR encoder exist only while a phone is paired or a code waits.
  - File bytes (≤ 10 MiB) pass through Dart as opaque buffers (§5.5 rule 1) and are never decoded.
  - Received images get native thumbnails.
- **New dependency:** `qr` (pure Dart, no transitive dependencies), for the QR matrix. Writing a QR encoder isn't worth it.
- **Packaging (M7 note):**
  - `libsodium23` is already a Depends (M4); sync needs it too.
  - `avahi-daemon` is a Recommends: sync works without it.
- **The D-Bus contract doesn't change.** Test probes use files in the probe directory, never the bus.

### The wire, byte for byte (v0.4.2 and both phones)

| Item | What both sides send |
|---|---|
| Transport | WebSocket text frames on TCP 43117, any path, no subprotocol, **no permessage-deflate**. Node's `ws` declines it; dart:io would accept the phone's offer unless told not to. Binary frames are ignored. |
| Frame | Standard padded base64 of nonce (24 bytes) ‖ `crypto_secretbox_easy(utf8(json), nonce, psk)`, with a 32-byte PSK. |
| Envelope | `{type, id, ts, plugin, payload, from?}`:<br>• `id` is a v4 UUID;<br>• `ts` is epoch ms (read any JSON number);<br>• `plugin` is `core`, `clipboard` or `file_transfer`.<br>The desktop never sends `from`. The phone stamps `from: {device_id, name}` on everything. |
| QR | JSON, in this key order:<br>• `v` 1;<br>• `device_id`;<br>• `name` (the hostname);<br>• `host`;<br>• `port` 43117;<br>• `psk` and `pubkey` (base64);<br>• `ts` (ms);<br>• `qr_id` (32 hex).<br>Valid for 60 000 ms from `ts`, and only once. |
| Short code | The PSK in base32 (alphabet `a–z2–7`, no padding): 52 characters, in 13 groups of 4 joined by `-`. |
| HELLO (phone → desktop) | `core`. The payload holds:<br>• `device_id`;<br>• `name`;<br>• `version`;<br>• `pubkey` (32 bytes);<br>• `nonce` (16 random bytes, base64);<br>• `signature`: ed25519 detached over UTF-8 `"<device_id>\|<env.ts>\|<nonce as sent>"`.<br>Phone 0.4.0 adds `app_version` and `os` ("Android 15"); 0.3.1 doesn't (`git diff v0.3.1` shows no other difference). The clock skew allowed is ±300 000 ms of `env.ts`. |
| ACK | `core` `{ref_id: <the HELLO's id>}`, to that phone only. Phones ignore it: they count themselves connected once their HELLO is written. |
| CLIP_NEW | `clipboard` `{kind, mime, preview, hash, content_inline?}`:<br>• `kind` is text, link, code, color or emoji;<br>• `preview` is at most 280 UTF-16 units;<br>• `hash` is the sha256 hex of the content (the desktop's `content_hash`);<br>• `content_inline` is base64.<br>The phone's own `hash` is a 31-polynomial, so the desktop ignores an incoming `hash` and hashes the bytes. The phone stores the desktop's `hash` as its unique key. |
| SYNC_REQUEST, UNPAIR | `core`, `{}`. Phones ignore the desktop's UNPAIR. |
| THEME (desktop → phone) | `core` `{mode: dark/light/oled, accent: "#RRGGBB"}`. The phone reads any other mode as dark, and a missing or bad accent as no change. |
| FILE_* | • **OFFER** `{transfer_id: "<ms hex>-<sha256 hex[0:12]>", name, mime, kind: image or file, size, hash (sha256 hex), chunk_count, chunk_size: 32768}`;<br>• **ACCEPT** `{transfer_id, start_chunk: 0}`;<br>• **CHUNK** `{transfer_id, chunk_index, data}` (base64 of up to 32 768 bytes);<br>• **DONE** `{transfer_id, ok: true}`;<br>• **CANCEL** `{transfer_id, reason}` (`too_large` or `user_cancelled`).<br>At most 10 485 760 bytes, both ways. Neither side times out. |
| mDNS | `_clippy._tcp`, port 43117, TXT `device_id=…` and `version=…`. The instance name is the first paired phone's name, else `clippy-desktop`. The phone queries only after 2 failed reconnects: PTR → SRV → A. It ignores TXT and the name and takes the first answer. |
| Dead | `CLIP_REQUEST` and `CLIP_LIST` are defined but never sent or handled (P11-23). |

## Calls made for this plan **[my call]**

1. **mDNS goes through Avahi on the system bus** (P11-08 ~).
   - **How:** `AvahiAdvertiser` publishes the table's service through `org.freedesktop.Avahi`:
     - `EntryGroupNew`, then `AddService(-1, -1, 0, name, "_clippy._tcp", "", "", 43117, txt)`, then `Commit`;
     - on a collision, `GetAlternativeServiceName` and add again;
     - when the daemon restarts (`NameOwnerChanged`), register again;
     - `Free` on stop.
   - **Why not v0.4.2's own responder (bonjour-service):**
     - Avahi answers on each interface with that interface's address. bonjour-service answers with every address, docker0's included, and the phone takes the first.
     - Avahi handles name conflicts and address changes.
     - No second socket sits on 5353 beside it.
   - **Windows (0.6):** it has its own responder on 5353 too. `DnsServiceRegister` (Windows 10 1809+) goes behind the same `Advertiser` interface.
   - **No Avahi:** it's logged and the server runs anyway. Phones connect by the QR's address, and mDNS only rescues an address change. Devices says so.
2. **The server** (P11-07 ~).
   - **Listener:** a dart:io `HttpServer` on `0.0.0.0:43117`.
   - **Upgrade by hand:** the RFC 6455 accept key, no extensions. Then `WebSocket.fromUpgradedSocket` takes a `GuardedSocket` that forwards everything and counts the bytes read before the session is keyed. dart:io has no frame-size limit (v0.4.2's `ws` capped frames at 100 MiB), and before keying the peer is anyone on the LAN.
   - **Unkeyed sessions** are closed after 64 KiB, after 10 s, or when an unkeyed connection would be the 9th.
   - **Keying:** the first frame is trial-decrypted against the pending PSK, then every non-revoked phone's PSK (v0.4.2's order).
     - A first frame no key opens is closed with 1008. v0.4.2 left it open, so a phone the desktop had forgotten looked connected forever.
     - A keyed session's bad frame is dropped. It never re-keys (v0.4.2 re-keyed).
   - **Pings:** the server pings every 10 s. dart:io closes a session whose pong doesn't come back, so a dead phone is noticed within 20 s.
   - **Writes:** each session writes through one `StreamController<String>` bound with `addStream`. Senders await `session.writable` before each file chunk, so at most a few chunks queue, and other envelopes interleave.
3. **Crypto:** `lib/codes/native/sodium.dart` moves to `lib/native/sodium.dart`, pure Dart, so `tool/` scripts can import it. It gains:
   - `secretbox_easy` / `open_easy`;
   - `crypto_sign_keypair` / `detached` / `verify_detached`;
   - `randombytes_buf`.

   It's still loaded lazily. There's no isolate: a 32 KB secretbox takes microseconds.
4. **Identity, QR and address** (P11-02 ~, P11-24 ~).
   - **Identity:** the QR's `device_id` and `pubkey` come from the `device_identity` row, created in v0.4.2's format if missing (`clippy-desktop-` + 16 hex, 32/64-byte ed25519). v0.4.2 used a fresh random pair per QR, so re-pairing the same computer left a dead duplicate on the phone. Phones key their pairings by this id, so a stable one replaces the old entry.
   - **PSK:** fresh per QR; `qr_id` fresh per QR.
   - **`host`:** the IPv4 of the default route's interface (`/proc/net/route`). Without one, the first private address, skipping `docker*`, `br-*`, `veth*`, `virbr*`, `tun*`, `wg*`, `tailscale*` and `zt*`. v0.4.2 could put docker0's 172.17.0.1 in the QR.
   - **No IPv4:** "Connect to Wi-Fi or Ethernet first" (v0.4.2 put 127.0.0.1 in the QR).
   - **Port in use:** "Port 43117 is in use by another program" (P11-03 ~).
5. **Pairing and HELLO** (P11-05, P11-09, P11-10, P11-11, P11-17 ~).
   - **The pairing path** is taken only by a session keyed with the pending PSK.
     - v0.4.2 took it for any HELLO while a code waited, so a paired phone reconnecting then had its PSK replaced by the code's.
     - Expired or used codes get no ACK, and the socket is closed.
     - Re-pairing keeps the phone's local label.
     - `os` and `app_version` are recorded at pairing too.
     - The pairing HELLO's signature isn't checked (as v0.4.2): the QR's PSK is the proof.
   - **Reconnecting:**
     - A HELLO must name the phone its PSK belongs to. Legacy rows heal as in v0.4.2: a different id with no row of its own takes the row over.
     - Revoked phones are refused.
     - With a 32-byte pubkey stored, a valid signature and a skew within ±300 s are **required**. v0.4.2 accepted a HELLO without a signature.
     - A refusal closes the socket and records the reason on the phone (Devices and the caption), because the phone itself only sees a disconnect.
   - **Backfill and SYNC_REQUEST** answer only the phone that asked. v0.4.2 broadcast them to every connected phone.
   - **UNPAIR from a phone** deletes the session's phone. v0.4.2 deleted `from.device_id`, else whichever phone said HELLO last. It then closes that phone's sessions, and stops the server when none are left.
   - `pair:unpair` (dead, P11-25) isn't carried.
6. **What never syncs** (P11-22 ~). One predicate, `syncable(ClipSummary)`: text-shaped, and not `isMaskedClip` (the panel's own mask rule, plan 3 Call 4).
   - It gates auto-sync, backfill, Send, multi-send and the outbox drain. A clip revealed with Ctrl U still never syncs.
   - **Never synced:**
     - 2FA codes (never clips, P09-08; `lib/sync/` can't import `lib/codes/`);
     - anything not captured (incognito, excluded apps, sensitive copies);
     - text-shaped content over 4096 bytes by auto-sync or backfill. Auto-sync still sends its preview-only CLIP_NEW (the P11-12 quirk is kept; phones drop it), and Send sends it in full.
   - **Only on purpose:** images and files.
   - **Never auto-synced:** merges, edits and picks. Only the capture pipeline's `onNewClip` feeds auto-sync, as in v0.4.2.
7. **Delivery and its failure** (spec §10; P12-07 ~). Phones acknowledge only HELLO, so the desktop can't prove a clip arrived. The model is what it can know.
   - **Sent:** a write to a live session stays *in flight* for 20 s (two ping rounds), then counts as **sent**. The copy says "Sent to Pixel 8", not the design's "Delivered".
   - **A clean close inside the window counts as sent.** The phone sends a close frame (1000) every time its app goes to the background (`suspend()`), and its background service reconnects at once. Treating that as a failure would warn every time someone taps Send and switches apps, and would send a 10 MB file twice.
   - **A session that ends with no close frame from the phone inside the window:** the server's ping timed out, or the socket died (1006).
     - Explicit sends (text and files) go back to the outbox, keeping their `created_at`. The phone is marked **not responding**.
     - Auto-sync writes aren't queued: the next HELLO's backfill carries them.
   - **Waiting** for a phone means its outbox rows, plus the backfill-eligible clips captured since its `last_seen` (at most 50).
   - **The footer's warning state** shows only for a real failure:
     - a not-responding phone;
     - a drain that stopped on an error;
     - a refused HELLO.

     An offline phone with clips waiting is just "offline · 3 clips waiting".
   - **Retry:**
     - with the phone connected, it drains its outbox now;
     - otherwise it says what's true: "Clips go when Pixel 8 reconnects. Open Clippy on the phone." The desktop can't call a phone.
   - **Per-clip state** (`DeliveryLog`) is kept in memory only. There's no schema change.
8. **Files** (P12-02, P12-04, P12-07, P12-08 ~).
   - **Target:** a send goes to the chosen phone only. v0.4.2 sent images to every connected phone.
   - **Name:** a `file` clip keeps its own name (its preview, path separators stripped). Images keep v0.4.2's `clip-<transfer_id>.<ext>`.
   - **Inbound:**
     - Offers are checked: the size; `chunk_count == ceil(size / chunk_size)`; `chunk_size ≤ 65 536`; `kind` image or file. Chunk indices are checked too.
     - Bytes go into one preallocated `Uint8List(size)`, then sha256.
     - A received file is tagged with its phone (`source_device_*`, "from Pixel 8"), and an image gets a native thumbnail.
     - Receiving still ignores "Accept clips from phone" and incognito, as v0.4.2: a sent file is deliberate.
   - **Failures**, each a failed row with Retry (outbound):
     - over 10 MiB before the offer;
     - no FILE_ACCEPT in 30 s;
     - FILE_CANCEL from the phone;
     - the session closing mid-transfer;
     - no inbound chunk for 30 s;
     - a size or hash mismatch.
   - **Concurrency:** at most 4 run at once; more wait in order.
9. **THEME** (P11-21 ~).
   - **Payload:**
     - `mode` is the resolved theme. Auto follows the OS live, so a dark OS sends `oled`.
     - `accent` is the chosen preset's hex. Bone (no accent) sends `null`, so the phone keeps its own: Bone's `#ECECF1` would vanish on the phone's light theme.
   - **When:** after each HELLO's ACK, and whenever the resolved theme or accent changes. v0.4.2 sent it on settings load and save only, so a phone connecting later waited for the next save.
10. **Incognito stays as v0.4.2 for phone traffic** (P06-05, ticked in M3, kept on purpose).
    - Clips and files from the phone still land: they're the phone's deliberate copies.
    - Nothing captured means nothing auto-syncs.
    - The backfill still runs.
    - The caption reads "Capture paused · Pixel 8 connected" (X§3.4).
11. **Designs in v2's language** (tokens, type and spacing from the design extract; one filled primary per row; key hints as caption text).
    - **Pair view** (`PanelScreen.pair`).
      - **Header:** the search header stays, read-only, as in colour detail.
      - **Body:** a row, padding `16px 20px`, gap 32:
        1. **QR tile:** 256 × 256, `#FFFFFF`, radius 4, modules `#000000`, a quiet zone of 2 modules. Modules are an integer number of pixels, centred, ECC M (v0.4.2's level). It stays dark-on-white in every theme so cameras read it.
           - Expired: modules at 15%, with "Code expired" (14/600, `#000`) and "New code Ctrl R" centred on it.
           - Paired: a `rgba(fg,.04)` square with a 24 px check in `--ok` and "Paired" (14/600).
        2. **Column, 360 wide:**
           - **Title** (18/600): "Pair a phone", "Pair another phone" (one is already paired), "That code timed out", "Couldn't start pairing" or "Paired with Pixel 8".
           - **Waiting:** three numbered steps (13/20 `--t2`, numbers mono 12 `--t3`): "Open Clippy on your Android phone", "Tap Pair with desktop", "Point the camera at this code". Then a hollow dot and "Waiting for your phone · expires 0:47" (12 `--t3`, tabular, ticking each second).
           - **Expired:** "Codes last a minute. Both devices need the same Wi-Fi, and a firewall must let the phone reach this computer on TCP port 43117." v0.4.2 named mDNS UDP 5353, but pairing never uses mDNS (P11-03 ~).
           - **Failed:** the reason, in `--warnt`.
           - **Paired:** the green dot and "Pixel 8 · synced just now". Then "Text clips sync automatically over your network, end-to-end encrypted. Send images and files with Ctrl Shift S." Then the primary "Done ↵" and the text button "Rename F2".
        3. **Column, 300 wide** (hidden once paired): "This computer · <hostname> · <host>" (12 `--t3`). The typed short code isn't shown: neither phone has anywhere to enter it, and it carries only the key, not the address (P11-01, P11-04 ~; see "Drafting questions" below). `shortCode` stays in `lib/sync/` with its test, for a phone that adds entry later.
      - **Footer:** the sync caption, then "New code Ctrl R · Back Esc", or "Done ↵ · Rename F2" once paired.
      - **Vertical (420):** the three blocks stack, the QR centred, and the body scrolls.
    - **Footer sync caption** (X§3.4). It's the footer's left side in every layout and the column's first line.
      - **States, first match wins:**

        | State | Dot | Text | Link |
        |---|---|---|---|
        | Paused | warn | "Capture paused" (+ " · Pixel 8 connected") | — |
        | Pairing | hollow | "Waiting for a phone to pair" | — |
        | Failure | warn | "Pixel 8 isn't responding · 2 clips waiting", "Pixel 8 · 2 clips didn't send" or "Pixel 8 was refused · its clock is 7 min off" | Retry, or Details for a refusal |
        | Connected | ok | "Pixel 8 · synced 2 s ago", or "Pixel 8 + 1 · synced 2 s ago" with two connected | — |
        | Offline | hollow | "Pixel 8 offline · last seen 3 h ago" (+ " · 3 clips waiting") | — |
        | None | hollow | "No phone paired ·" | Pair |

      - **Copy and time:** text is `--t3`, and `--warnt` in the warning states. "synced …" is the last envelope either way with that phone: "just now" under 5 s, then "N s ago", then `relativeTime`'s steps. It re-ticks every 5 s while shown (v0.4.2 polled every 5 s).
      - **Clicks:** clicking the text opens Settings → Devices.
    - **Send surfaces:**
      - Labels name the phone: "Send to Pixel 8". Images and files add " · up to 10 MB" on the stage, in the footer actions and in the tooltip "Files up to 10 MB · Ctrl Shift S" (P12-03 ~). Masked clips never get Send.
      - The default target is the most recently active connected phone, else the most recently seen.
      - With two or more phones, the context menu's item becomes "Send to ›": a 220-wide submenu with each phone, a green dot and "connected", or a hollow dot and "offline · queue" (X§3.5 S2).
    - **Spotlight's info block** (X§3.3 S12) gains a **Phone** row while a phone is paired:
      - "Sent to Pixel 8 · 2 s ago" or "Sending to Pixel 8…";
      - warn: "Not delivered · Pixel 8 offline · will retry" or "Not delivered · <reason>";
      - "Never syncs · hidden clip";
      - "Not synced · over 4 KB · Ctrl Shift S sends it";
      - hidden when nothing is known.

      The secondary button becomes "Retry sending Ctrl Shift S" while it's waiting or failed.
    - **Transfers pane** (X§3.10 S11).
      - **Horizontal layouts:** 460 wide on the body's left, padding `12px 16px`, a right hairline, gap 4. The layout gets the rest, and the strip's thumb starts at 472.
        - **Header:** "Transfers" (13/500) and "2 of 4 slots in use" (+ " · 1 waiting"), 12 `--t3`.
        - **Line 1:** the glyph (`up`, `down`, or `warn` in `--warnt`), the name (13, ellipsis), "6.1 of 9.4 MB · 3 s left" (12 tabular `--t3`), then ×.
        - **Line 2:** indented 22. A 2 px track `rgba(fg,.12)` with an `rgba(fg,.8)` fill, then "to Pixel 8" (12 `--t3`, 72 wide). A failed row has the reason in `--warnt`, "· to Pixel 8", and the text button Retry.
        - **Lifetimes:** done rows read "Sent · 9.4 MB" or "Received · 3.4 MB" for 1.5 s. Failed rows stay until × or Retry, and don't hold a slot. At most 3 failed rows show; the oldest goes first.
      - **Vertical:** the rows stack full width above the footer, without the header.
      - **Where it shows:** on list screens only. Settings, edit, colour, Pair and Codes hide it, and transfers carry on.
      - **Toasts** sit above the footer and never cover it (P12-09 ~).
    - **Settings → Devices**, between Layout and Actions (v0.4.2's place). Its description: "Phones that sync with this computer over your network, end-to-end encrypted."
      - **Group "Phones"** (640): a 52 h row per phone, in v0.4.2's order (primary, then last seen):
        - the state dot;
        - the label (14/500), or its inline field while renaming;
        - a sub-line (12 `--t3`): "Android 15 · Clippy 0.4.0", else "Android", then " · paired 12 Oct 2026 · key 3F2A 9C1B" (the first 4 bytes of sha256(pubkey), upper hex), or " · no key yet";
        - on the right, the state ("Connected", "Offline · last seen 3 h ago", warn "2 clips waiting" or "Refused: …"), then "Rename F2" and "Unpair Del".
        - Unpair confirms inline: "Unpair Pixel 8? It stops syncing until you pair it again." with "Unpair Del ↵" and "Keep Esc".
        - None: "No phones paired yet".
      - **Group "Pair"** (300): the primary "Pair a phone" or "Pair another phone". Under it, 12 `--t3`:
        - "Phones reach this computer at 192.168.1.42, port 43117";
        - warn: "Port 43117 is in use by another program: phones can't connect";
        - "Network discovery is off (Avahi isn't running). If this computer's address changes, pair again."
    - **General** gains a "Phone" group:
      - "Auto-sync to phone" (`auto_sync_outgoing`), note "Text, links, code, colours and emoji up to 4 KB. Hidden clips never sync.";
      - "Accept clips from phone" (`auto_sync_incoming`).

      Both are read at every message.
12. **Keys follow Panel v2** (typing always searches; the brief §5 keymap):

    | Action | Key |
    |---|---|
    | Send to phone: the selected clip, or the chosen ones | Ctrl Shift S (v0.4.2's Ctrl S is Favourite in v2) |
    | Pair a phone | Ctrl K "Pair a phone…", the footer's Pair, the empty state, Devices (Ctrl P is the type menu, PX-17) |
    | Pair view | Ctrl R new code (v0.4.2's R), ↵ Done, F2 rename (Devices with the field open), Esc back (cancels a waiting code) |
    | Devices | F2 rename and Del unpair the focused phone; Del or ↵ confirms, Esc keeps |
    | A transfer | × or Retry on the row; Ctrl K "Cancel sending <name>", "Retry sending <name>" |
    | The caption's Retry | the link, or Ctrl K "Retry sending to <phone>" |

    **Esc no longer cancels a transfer** (PX-21, P12-06 ~). In v2, Esc clears and then closes, and a transfer in flight would turn "close" into "cancel".
13. **How the wire is proven** (roadmap "rows to watch"; Task 2 builds it).
    - **Against Electron first.** v0.4.2's compiled sync code runs under `ELECTRON_RUN_AS_NODE=1` (the Electron binary as Node, as `desktop/`'s `npm test` does; never the app). Its transcript is the baseline, and every difference in the Flutter run must be a Call above.
    - **The fake phone is a port of the phone's own wire code,** sharing only `lib/native/sodium.dart`. Reusing `lib/sync/` would make the test circular.
    - **The sandbox is a network namespace plus a private system bus.** `bwrap --unshare-net` works here (checked: only `lo` inside, and 43117 binds privately), but the real system bus socket is still visible, so Avahi calls must go to a private one. A test-only `--sync-host 127.0.0.1` puts loopback in the QR.
    - **Independent vectors** come from Electron's own `libsodium-wrappers`.
    - **The real phones** (0.3.1 from the Play Store, and `mobile/` 0.4.0) are paired by the owner on a test profile (Task 13). Agents never run 0.5 on the real network.
14. **Memory.**
    - **No phone:** nothing new is live: no socket, no system-bus client, no libsodium, no QR.
    - **Paired:** one listening socket, a session per connected phone, and one system-bus connection.
    - **The gate:** `tool/mem/run.sh --paired` runs with a paired fixture and the fake phone connected throughout, with one 10 MiB transfer each way before the rounds. Same budgets: NVIDIA ≤ 260, Mesa ≤ 190.
    - **NVIDIA** sits at 253–259 after M3/M4, so this gate may fail. It's then **for the owner**, with a heap profile, as plan 3's was.

### Drafting questions, settled **[my call]** (the owner asked for M3–M7 without check-ins)

1. **The typed short code** isn't shown in the Pair view: no phone can use it (above). Cost if wrong: one text block.
2. **v0.4.2's sync code as Node** (`ELECTRON_RUN_AS_NODE=1`) runs only inside `tool/it/netns.sh`'s sandbox: a temp HOME, no display, a private network and system bus. That isn't running the Electron app in the owner's session, which stays forbidden.
3. **The real-phone run** (0.3.1 and 0.4.0 on a test profile) is the owner's; it's listed in the final report as a manual check. Agents never run 0.5 on the real network.
4. **The memory budget applies while paired**: a paired phone is a normal resting state. If `--paired` fails, it's reported with a heap profile, as plan 3's NVIDIA edge was.

## Review Focus

1. **A paired phone reconnects while a pairing code waits.** v0.4.2 replaced its PSK with the code's and consumed the code. The phone must reconnect as itself, its key and label unchanged, and the code still unused (Task 6 test).
2. **The phone drops off Wi-Fi mid-send** (a half-open socket). The send must become "not delivered", go back to the outbox, and show in the caption and Spotlight. The next HELLO delivers it exactly once (Task 7 test, with a client that stops answering pings).
3. **A laptop with Docker, libvirt or a VPN.** The QR must carry the Wi-Fi address, not 172.17.0.1 or 192.168.122.1 (Task 1 test, with injected interfaces and `/proc/net/route`).
4. **A phone whose clock is 5+ minutes off.** v0.4.2 refused its HELLO silently, while the phone showed "connected" and nothing synced. The socket must close, and Devices and the caption must say "its clock is 7 min off" (Task 6 test).
5. **Hostile or broken LAN input:**
   - a browser or port scanner on 43117;
   - 1 MiB of garbage before keying;
   - an 11 MiB FILE_OFFER, chunk indices out of range, or a wrong hash.

   Each is closed, refused or reported, with no crash and memory bounded (Task 4 and Task 8 tests).

---

### Task 1: The wire's pure parts, checked against Electron's vectors

**Files:**
- Move: `lib/codes/native/sodium.dart` → `lib/native/sodium.dart` (update `lib/codes/` imports)
- Create:
  - `lib/sync/frame.dart`;
  - `lib/sync/envelope.dart`;
  - `lib/sync/pairing_payload.dart`;
  - `tool/it/make_sync_vectors.mjs`;
  - `test/sync/fixtures/vectors.json`.
- Test: `test/native/sodium_test.dart`, `test/sync/frame_test.dart`, `test/sync/envelope_test.dart`, `test/sync/pairing_payload_test.dart`

**Interfaces:**
- Produces:
  ```dart
  // lib/native/sodium.dart (added to Sodium)
  Uint8List randomBytes(int n);
  Uint8List secretboxEasy(Uint8List message, Uint8List nonce, Uint8List key);    // nonce 24, key 32
  Uint8List? secretboxOpenEasy(Uint8List cipher, Uint8List nonce, Uint8List key); // null when it fails
  ({Uint8List publicKey, Uint8List secretKey}) signKeypair();                     // 32 / 64
  Uint8List signDetached(Uint8List message, Uint8List secretKey);                 // 64
  bool signVerifyDetached(Uint8List signature, Uint8List message, Uint8List publicKey);
  // lib/sync/frame.dart
  String sealFrame(Uint8List psk, List<int> plaintext, {Uint8List? nonce});
  Uint8List? openFrame(Uint8List psk, String frame);  // null: bad base64, < 24 bytes, wrong key
  // lib/sync/envelope.dart
  const syncPort = 43117, inlineLimit = 4096, chunkSize = 32768, maxFileSize = 10485760,
      helloSkewMs = 300000, pairingTtlMs = 60000;
  class Envelope {
    Envelope(this.plugin, this.type, this.payload, {String? id, int? ts, this.from});
    final String type, id, plugin; final int ts; final Map<String, Object?> payload;
    final ({String deviceId, String name})? from;
    String encode();                        // v0.4.2's key order; no `from` when null
    static Envelope? decode(String json);   // null when malformed; ts from any JSON number
  }
  String uuid4();
  // lib/sync/pairing_payload.dart
  class PairingPayload { /* v, deviceId, name, host, port, psk, pubkey (base64), ts, qrId */ String encode(); }
  String shortCode(Uint8List psk);
  String? defaultRouteInterface(String procNetRoute);
  String? pickLanAddress(List<({String iface, String address})> ipv4, {String? defaultIface});
  ```

- [ ] **Vectors:** `node tool/it/make_sync_vectors.mjs > test/sync/fixtures/vectors.json` (plain Node, `desktop/node_modules/libsodium-wrappers`, fixed PSK, nonce and seed). It writes:
  - `encryptEnvelope`'s frame;
  - a detached signature over `"phone-1|1735000000000|AAECAwQFBgcICQoLDA0ODw=="`;
  - `payloadToShortCode`;
  - `JSON.stringify(makePairingPayload(...))` with fixed fields.
- [ ] **Tests:**
  - **Vectors:**
    - `openFrame` decrypts Electron's frame;
    - `sealFrame` with the fixed nonce reproduces it byte for byte;
    - Electron's signature verifies, and one flipped bit doesn't;
    - `shortCode` equals Electron's: 52 characters in 13 groups;
    - `PairingPayload.encode()` equals Electron's JSON for the same values.
  - **Frames:** `openFrame` is null for a wrong key, 23 bytes, invalid base64 and an empty string.
  - **Envelopes:**
    - phone 0.4.0's HELLO (with `from`, `os`, `app_version`) and 0.3.1's both decode;
    - `ts: 1.735e12` reads as an int;
    - no `payload` → null;
    - an unknown type survives;
    - `uuid4()` matches the v4 pattern.
  - **Address:**
    - docker0 `172.17.0.1`, virbr0 `192.168.122.1` and wlp2s0 `192.168.1.42`, with the default route on wlp2s0 → `192.168.1.42`;
    - with no route, it's chosen by skipping the virtual names;
    - only loopback → null;
    - `defaultRouteInterface` picks the `00000000` destination with the lowest metric.
  - **M4 still passes:** `test/codes/ente_test.dart`.
- [ ] **Implement.** Base64 is `dart:convert`'s standard, padded, alphabet. JSON keys are written in the table's order.
- [ ] Commit `feat(flutter): the sync wire's pure parts, checked against Electron's vectors`.

### Task 2: The fake phone, the network sandbox, and the Electron v0.4.2 baseline

**Files:**
- Create:
  - `tool/it/netns.sh`;
  - `tool/it/fake_phone.dart`;
  - `tool/it/fake-avahi.js` (gjs: `org.freedesktop.Avahi` Server and EntryGroup on the private system bus; logs each call);
  - `tool/it/electron_host.cjs`;
  - `tool/it/seed_sync_db.dart`;
  - `tool/it/sync.sh`;
  - `tool/it/fixtures/sync-electron-v0.4.2.txt`.
- Modify: `tool/it/session.sh` (`--net` runs the session through `netns.sh`)

**Interfaces:**
- Produces:
  - **`netns.sh -- <cmd…>`:** the command, in a private network namespace with a private system bus; `$T` is shared.
  - **`dart run tool/it/fake_phone.dart <step> --qr qr.json | --psk <b64> --id <id> [--host H] [--hello 031|040] [--key seed.bin]`:** prints one `OK`/`FAIL` line per expectation.
  - **The probe directory contract (Task 13 implements it in the app):** the host writes `qr.json` after `pair`. It reads commands appended to `cmd`, one per line:
    - `pair`;
    - `send <clipId> [deviceId]`;
    - `captured <text>`, for the Electron host only (Flutter captures through `clip_offer`);
    - `unpair <deviceId>`;
    - `retry`;
    - `theme`.

    Results are logged as `[sync] …`.

- [ ] **Prove the sandbox first:**
  - `tool/it/netns.sh -- ip -4 -o addr` lists only `lo`.
  - `tool/it/netns.sh -- sh -c 'echo $DBUS_SYSTEM_BUS_ADDRESS'` points into `$T`.
  - A listener on 43117 inside doesn't appear in `ss -ltn` outside.
  - `tool/it/session.sh --net -- true` exits 0: headless mutter comes up inside the namespace (unproven so far; only `ip` and a bind were checked).

  If bwrap can't make the namespace, or mutter won't run in it, stop and ask the owner. No loop may fall back to the real network.
- [ ] **Electron's build is v0.4.2:** `git diff --quiet v0.4.2 -- desktop/electron`, then `cd desktop && npx tsc -p tsconfig.electron.json`.
- [ ] **Fake phone:** a port of `mobile/lib/services/{crypto_service,envelope,file_transfer_service}.dart` and `SyncConnection`'s `_buildHello`, `_send`, `sendText` and `_onMessage`, onto `lib/native/sodium.dart` and `dart:io` `WebSocket.connect(…, compression: CompressionOptions.compressionDefault)`. That's the phone's own offer.
- [ ] **The script** (`sync.sh [--electron] [--quick]`, each step a named check). Its DB, seeded by `seed_sync_db.dart`, holds:
  - texts `"alpha"` and `"beta"`;
  - `ghp_` + 36 characters;
  - a 5000-byte text;
  - a 300 KB PNG;
  - a link.

  The steps:
  1. **pair:**
     - QR fields and types;
     - an ACK `{ref_id}` within 2 s;
     - the backfill: exactly `alpha`, `beta` and the link, oldest first, each inlined with `hash` = sha256 hex.
  2. **clip in:** a phone CLIP_NEW with `from` is stored with source `from <name>` and the device columns. It's not on the clipboard (`xclip -o`).
  3. **clip out:**
     - a capture of `"gamma"` arrives as CLIP_NEW;
     - a capture of `sk_live_` + 24 characters doesn't, within 3 s.
  4. **send:**
     - `send <5000-byte id>` arrives in full;
     - `send <png>` runs OFFER → ACCEPT → 10 CHUNKs → DONE, with the size and sha256 checked by the phone.
  5. **file in:**
     - a 300 KB PNG becomes an image clip with a thumbnail row;
     - an 11 MiB offer gets `FILE_CANCEL too_large`;
     - a wrong-hash file makes no clip.
  6. **reconnect:**
     - 0.4.0's HELLO → ACK, with `device_os` set;
     - 0.3.1's → ACK, with `device_os` kept;
     - a bad signature, a 301 s skew, or no signature with a stored key → no ACK.
  7. **outbox:** with the phone away, `send <text>` leaves an outbox row; on reconnect the CLIP_NEW comes after the ACK and backfill, and the outbox empties.
  8. **code reuse:**
     - a second phone with the used QR → no ACK;
     - a paired phone reconnecting while a new code waits → ACK as itself;
     - the code at 61 s → no ACK (skipped with `--quick`).
  9. **theme:** `theme` → THEME `{mode, accent}`.
  10. **mDNS:** fake Avahi's log, or the recorded bonjour publish, shows the name, `_clippy._tcp`, port 43117 and `device_id`/`version`.
  11. **unpair:** UNPAIR from the phone deletes its row.
- [ ] **Run `tool/it/sync.sh --electron`** and save the transcript. Where v0.4.2 behaves as the Calls change, the step records v0.4.2's result: `want_flutter` lines name the Call. Expected v0.4.2 results:
  - step 3's secret is sent;
  - step 6's refusals leave the socket open;
  - step 8's paired-phone reconnect overwrites its PSK;
  - step 5's damaged file is silent.
- [ ] Commit `test(flutter): a fake phone and v0.4.2's sync as the baseline, in a private network`.

### Task 3: Sync tables and the never-sync rule

**Files:**
- Modify: `lib/data/clippy_db.dart` (a "Sync tables" section)
- Create: `lib/sync/syncable.dart`
- Test: `test/data/sync_tables_test.dart`, `test/sync/syncable_test.dart`, with `test/fixtures/` gaining a v0.4.2 DB holding paired rows (one legacy: empty pubkey, id `clippy-phone`) and outbox rows

**Interfaces:**
- Produces:
  ```dart
  class PairedDevice { String deviceId, name; String? localLabel, os, appVersion; Uint8List pubkey, psk;
    int pairedAt, lastSeen; String get label; }
  List<PairedDevice> pairedDevices();  // not revoked; primary_device DESC, last_seen DESC
  void savePairing({required String deviceId, required String name, required Uint8List pubkey,
      required Uint8List psk, required int nowMs, String? os, String? appVersion}); // upsert: keeps local_label
  void markSeen(String deviceId, {required int nowMs, String? os, String? appVersion}); // ≤ 60 / ≤ 30, coalesce
  void setPubkey(String deviceId, Uint8List pubkey);
  bool healDeviceId(String from, String to);  // only when `to` has no row
  void renameDevice(String deviceId, String label);  // blank clears
  void deletePairing(String deviceId);
  ({String deviceId, Uint8List publicKey, Uint8List secretKey}) deviceIdentity(); // creates v0.4.2's row if missing
  class OutboxEntry { int id; String deviceId; String kind; int? clipId; int createdAt, attempts; String? lastError; }
  bool enqueueResend(String deviceId, int clipId, {required int nowMs, int? createdAt}); // false: already queued
  List<OutboxEntry> outboxFor(String deviceId);  // created_at ASC
  void removeOutbox(int id); void bumpOutbox(int id, String error); int purgeOutbox(int nowMs); // > 24 h
  ({ContentType type, String mime, Uint8List content, String hash, String preview})? syncContent(int id);
  // lib/sync/syncable.dart
  bool syncable(ClipSummary c);                                      // text-shaped && !isMaskedClip(c)
  List<int> backfillIds(ClippyDb db, {int limit = 50, int? sinceMs}); // oldest first
  ```

- [ ] **Tests:**
  - **v0.4.2's tables:**
    - the fixture's rows read back in v0.4.2's order;
    - revoked rows are hidden;
    - `savePairing` on an existing id keeps `local_label`;
    - `markSeen` keeps `device_os` when given null;
    - `healDeviceId` refuses an id that has a row.
  - **Identity:**
    - `deviceIdentity()` creates `clippy-desktop-` + 16 hex and 32/64-byte keys, once;
    - v0.4.2's row is read unchanged.
  - **Outbox:**
    - FIFO;
    - one row per phone and clip;
    - `purgeOutbox` drops only rows older than 24 h;
    - deleting a clip leaves `clip_id` NULL (foreign keys are on).
  - **Backfill:**
    - the 50 newest text-shaped clips of ≤ 4096 **bytes**, oldest first;
    - a `ghp_` token, a JWT and a PEM block are skipped, and older eligible clips fill their places;
    - images, files, a 4097-byte text, and a 2000-emoji string of 8000 bytes never appear;
    - `sinceMs` counts only newer clips.
  - **`syncable`:** false for masked clips, revealed or not; true for links, colours and emoji.
  - **Source guard:** no file under `lib/sync/` imports `../codes/` (read from disk).
- [ ] **Implement.** Backfill pages newest-first, 100 rows at a time, through `ClipSummary`, until 50 are syncable or history ends.
- [ ] Commit `feat(flutter): sync tables in v0.4.2's shape, and one never-sync rule`.

### Task 4: The server

**Files:**
- Create: `lib/sync/server.dart`, `lib/sync/guarded_socket.dart`
- Test: `test/sync/server_test.dart`

**Interfaces:**
- Consumes: `openFrame`, `sealFrame`, `Envelope` (Task 1).
- Produces:
  ```dart
  enum KeySource { pending, paired }
  typedef Candidate = ({Uint8List psk, KeySource source, String? deviceId});
  class Session { String get id; InternetAddress get peer; KeySource? get keyedBy; String? deviceId, deviceName;
    Future<void> get writable; bool get peerClosed;  // the phone sent a close frame (vs ping timeout or 1006)
    void send(Envelope e); void close([int code = 1000]); }
  class SyncServer {
    SyncServer({required List<Candidate> Function() candidates, required void Function(Session, Envelope) onEnvelope,
        required void Function(Session) onClosed, InternetAddress? address, int port = syncPort,
        Duration ping = const Duration(seconds: 10), Duration keyWithin = const Duration(seconds: 10),
        int preKeyBytes = 65536, int maxUnkeyed = 8});
    Future<void> start();  // SocketException when the port is taken
    Future<void> stop(); int get port; Iterable<Session> get sessions;
    void sendTo(String deviceId, Envelope e); void broadcast(Envelope e); void dropDevice(String deviceId);
  }
  ```

- [ ] **Tests** (`127.0.0.1:0`, dart:io clients):
  - **Keying:**
    - a frame sealed with a phone's PSK keys the session to it;
    - the pending PSK keys `KeySource.pending`;
    - a first frame no key opens → closed (1008);
    - a keyed session's bad frame is dropped and doesn't re-key;
    - binary frames are ignored.
  - **Review Focus 5:**
    - 1 MiB of garbage before keying → closed at 64 KiB, with RSS growth under 4 MiB;
    - no frame within `keyWithin` (short override) → closed;
    - a 9th unkeyed connection → closed;
    - an HTTP GET → 404, and the server still serves.
  - **Upgrade:** no `Sec-WebSocket-Extensions` in the response when the client offers permessage-deflate.
  - **Pings:** a client that stops answering is closed within two `ping` periods (short override).
  - **Backpressure:** 320 chunk sends to a client that reads slowly, each awaiting `writable`, keep under 5 frames queued.
  - **Routing:**
    - `sendTo` reaches only that phone's sessions;
    - `stop` closes everything and frees the port (rebinding works);
    - a taken port → `SocketException`.
- [ ] **Implement.** The handshake follows RFC 6455 §4.2.2, checking the `Upgrade`, `Connection` and `Sec-WebSocket-Version: 13` headers. `GuardedSocket` forwards every `Socket` member and counts bytes in `listen` until `keyed`.
  - **Fallback:** if `fromUpgradedSocket` won't take the wrapper, use `WebSocketTransformer.upgrade(req, compression: CompressionOptions.compressionOff)`, keep the time and count limits, and record the size risk in the ledger.
- [ ] Commit `feat(flutter): the sync server, closed to strangers`.

### Task 5: mDNS through Avahi

**Files:**
- Create: `lib/sync/advertiser.dart`
- Test: `test/sync/advertiser_test.dart` (a fake Avahi on a private `DBusServer`)

**Interfaces:**
- Produces:
  ```dart
  abstract class Advertiser {
    Future<bool> start({required String name, required String deviceId, required int port, required String version});
    Future<void> stop(); bool get active;
  }
  class AvahiAdvertiser implements Advertiser { AvahiAdvertiser({DBusClient Function()? systemBus}); }
  ```

- [ ] **Tests:**
  - **Publish:** `AddService(-1, -1, 0, "clippy-desktop", "_clippy._tcp", "", "", 43117, ["device_id=clippy-desktop", "version=0.5.0"])`, then `Commit`.
  - **Collision:** a `StateChanged(3)` leads to `GetAlternativeServiceName`, then a second `AddService` with that name.
  - **No Avahi:** `start` returns false within 2 s, without throwing.
  - **Restart:** a new owner of `org.freedesktop.Avahi` gets the service again.
  - **Stop:** `Free`.
- [ ] **Implement.** The bus is created only in `start` and closed in `stop`.
- [ ] Commit `feat(flutter): advertise sync through Avahi`.

### Task 6: The sync service: pairing, HELLO, unpairing and its lifecycle

**Files:**
- Create: `lib/sync/sync_service.dart`
- Test: `test/sync/pairing_test.dart`, `test/sync/hello_test.dart`

**Interfaces:**
- Consumes: Tasks 1, 3, 4 and 5.
- Produces:
  ```dart
  sealed class PairingState {}  // Waiting(qrJson, shortCode, expiresAtMs, host, hostName) · Expired() ·
                                // Failed(String reason) · Paired(PairedDevice phone)
  class PhoneStatus { PairedDevice device; bool connected; int? lastActivityMs; int waiting;
    String? problem; bool notResponding; }
  class SyncService extends ChangeNotifier {
    SyncService({required ClippyDb db, required Settings Function() settings, required String version,
        Advertiser Function()? advertiser, InternetAddress? bindAddress, int port = syncPort,
        String? hostOverride, Future<String?> Function()? lanAddress, int Function()? nowMs});
    Future<void> start();                   // binds nothing unless a phone is paired
    Future<void> beginPairing();            // → pairing.value Waiting or Failed
    void cancelPairing();
    ValueListenable<PairingState?> get pairing;
    List<PhoneStatus> phones(); bool get listening; bool get discoverable;
    Future<void> unpair(String deviceId); void rename(String deviceId, String label);
    Future<void> stop();
  }
  ```

- [ ] **Tests** (a real server on `127.0.0.1:0`, frames sealed by the test, a fake clock):
  - **Pairing:**
    - the pending-keyed HELLO saves the phone (name, pubkey, PSK, `os`, `app_version`), ACKs `{ref_id}`, and `pairing` becomes `Paired`;
    - the same code again → no ACK, closed;
    - at 60 001 ms → no ACK, closed, and the pending PSK stops keying.
  - **Review Focus 1:** a paired phone reconnecting with its own PSK while a code waits:
    - is ACKed as itself;
    - its PSK and label are unchanged;
    - `pairing` is still `Waiting`.
  - **Reconnect** (Review Focus 4):
    - a valid signature → ACK, and `last_seen` is updated;
    - a bad signature → closed, problem "Refused: the phone's key doesn't match. Pair it again.";
    - a skew of 301 s or 420 s → closed, problem "Refused: Pixel 8's clock is 7 min off";
    - no signature with a stored key → refused;
    - a HELLO naming another paired phone's id → refused.
  - **Legacy and old phones:**
    - a legacy row (`clippy-phone`, empty pubkey) heals to the HELLO's id and stores its pubkey;
    - revoked → refused;
    - 0.3.1's HELLO keeps `device_os`.
  - **Unpairing:**
    - UNPAIR from a phone deletes **the session's** phone, whatever `from` says, closes it, and the server stops with none left;
    - `unpair()` sends UNPAIR first, then closes that phone's sessions and deletes its row; the server stops with none left.
  - **Lifecycle:**
    - `cancelPairing` with none paired stops the server;
    - `start()` with none paired binds nothing (the port stays free).
  - **Start failures:**
    - a taken port → `Failed("Port 43117 is in use by another program")`;
    - no address → `Failed("Connect to Wi-Fi or Ethernet first")`.
  - **The QR:**
    - `device_id` and `pubkey` come from `deviceIdentity()`;
    - `psk` and `qr_id` are new each time;
    - `name` is the host name;
    - `host` is the picked address, or `hostOverride`.
- [ ] **Implement.** The advertiser starts and stops with the server, named as v0.4.2 names it.
- [ ] Commit `feat(flutter): pairing and HELLO, wire-compatible with phones 0.3.1 and 0.4.0`.

### Task 7: Clipboard sync, the outbox and delivery

**Files:**
- Create: `lib/sync/clipboard_sync.dart`, `lib/sync/delivery.dart`
- Modify: `lib/sync/sync_service.dart`
- Test: `test/sync/clipboard_sync_test.dart`, `test/sync/delivery_test.dart`

**Interfaces:**
- Produces:
  ```dart
  sealed class SendResult {}  // Sent(name) · Queued(name) · Refused(String message) · Transferring(id)
  sealed class Delivery {}    // Sending(name) · SentTo(name, atMs) · Waiting(name) · NotDelivered(name, reason) ·
                              // NeverSyncs() · TooBigToAutoSync()
  class SyncService {
    void onLocalClip(int id, ContentType type);           // only CapturePipeline.onNewClip calls it
    Future<SendResult> send(int clipId, {String? deviceId});
    Future<void> retry();
    void pushTheme();
    Delivery? deliveryOf(int clipId);
    void Function(int clipId, ContentType type)? onRemoteClip;  // the panel re-lists; links get previews
  }
  ({String mode, String? accent}) themePayload(Settings s, Brightness platform);
  ```

- [ ] **Tests:**
  - **After a HELLO,** in this order: ACK, THEME, then the backfill (to that phone only; another connected phone gets nothing), then the outbox drain. SYNC_REQUEST → a backfill to the requester only.
  - **Auto-sync:**
    - a text capture → CLIP_NEW to every connected phone, inlined at ≤ 4096 bytes, preview-only above;
    - a masked clip, an image, or "Auto-sync to phone" off → nothing.
  - **Incoming:**
    - an inline CLIP_NEW → a clip with source `from Pixel 8` and the device columns, `onRemoteClip` once, nothing on the clipboard, no prune;
    - a duplicate → nothing;
    - "Accept clips from phone" off → dropped;
    - a kind outside the five, no `content_inline`, or bad base64 → dropped;
    - stored while incognito (P06-05).
  - **Send:**
    - a 10 KB text to a connected phone → one targeted, inlined CLIP_NEW;
    - to an offline phone → one outbox row and `Queued`, with a second send of the same clip still one row;
    - a masked clip → `Refused("Hidden clips never sync to your phone")`.
  - **Review Focus 2:** a client that stops answering pings right after a targeted send:
    - within 20 s the clip is back in the outbox, with its original `created_at`;
    - the phone is `notResponding` and `waiting == 1`;
    - `deliveryOf` goes Sending → NotDelivered;
    - the reconnect sends it once → SentTo.
  - **A clean close is not a failure:** a client that sends a 1000 close 3 s after a targeted send leaves no outbox row, no `notResponding`, and SentTo. The test records what dart:io's `closeCode` reads on a ping timeout and on a peer's close, so the rule in `Session.peerClosed` (the phone sent a close frame) rests on observed values, not assumed ones.
  - **Waiting:** outbox rows plus `backfillIds(sinceMs: lastSeen)`, at most 50.
  - **Drain:**
    - it stops at the first error, bumping `attempts` and setting `last_error`;
    - a NULL-clip row is removed.
  - **Retry:**
    - connected → drains now;
    - offline → the message "Clips go when Pixel 8 reconnects. Open Clippy on the phone."
  - **THEME:**
    - `oled`, `dark` or `light`; a dark OS on Auto → `oled`;
    - the accent hex, or `null` for Bone;
    - sent again when the theme or accent changes, not on other saves.
  - **Purge:** `purgeOutbox` runs at `start()`.
- [ ] **Implement.**
- [ ] Commit `feat(flutter): auto-sync, Send, the outbox, and honest delivery`.

### Task 8: File transfer

**Files:**
- Create: `lib/sync/transfers.dart`
- Modify: `lib/sync/sync_service.dart`
- Test: `test/sync/transfers_test.dart`

**Interfaces:**
- Produces:
  ```dart
  enum TransferStatus { waiting, running, done, failed }
  class Transfer { String id; bool outbound; String name, kind, deviceName; int size, moved, startedMs;
    TransferStatus status; String? failure; int? bytesPerSecond; Duration? eta; int? clipId; }
  class Transfers extends ChangeNotifier {
    Transfers({required ClippyDb db, required Future<Uint8List?> Function(Uint8List png) cutThumbnail,
        int Function()? nowMs});
    List<Transfer> get rows;                       // running and waiting first, then failed (max 3)
    void cancel(String id); Future<void> retry(String id); void dismiss(String id);
  }
  // SyncService gains `Transfers get transfers`; send() of an image or file returns Transferring(id).
  ```

- [ ] **Tests:**
  - **Outbound:**
    - `transfer_id` matches `^[0-9a-f]+-[0-9a-f]{12}$`;
    - the name is `clip-<transfer_id>.png` for an image, and the clip's own name for a `file` clip;
    - `chunk_count = ceil(size / 32768)`, and `hash` is the sha256 hex;
    - chunks follow ACCEPT from its `start_chunk`, then `FILE_DONE {ok: true}`;
    - only the chosen phone gets it (P12-08 ~).
  - **Size:** 10 485 761 bytes → failed "Too large to send. Files can be up to 10 MB." before any offer; 10 485 760 sends.
  - **Failures:**
    - no ACCEPT in 30 s → "Pixel 8 didn't answer";
    - `FILE_CANCEL too_large` → "Too large for the phone. Files can be up to 10 MB.";
    - any other reason → "Cancelled on Pixel 8";
    - the session closing mid-send → "Pixel 8 disconnected";
    - Retry offers again, or queues when the phone is offline.
  - **Inbound:**
    - OFFER → `ACCEPT {start_chunk: 0}`;
    - chunks out of order assemble into an image clip whose preview is the name, with separators stripped;
    - source `from Pixel 8`, the device columns, and a thumbnail ≤ 320 px from `cutThumbnail`;
    - existing content is bumped to the top;
    - stored with Accept off and while incognito (P12-04 kept).
  - **Review Focus 5:**
    - an 11 MiB offer → `FILE_CANCEL too_large` and a failed row "Pixel 8 tried to send a file over 10 MB";
    - a bad `chunk_count`, an index out of range, or a kind other than image/file → FILE_CANCEL and a failed row;
    - a wrong hash → "It arrived damaged", and no clip;
    - no chunk for 30 s → "Pixel 8 stopped sending".
  - **Cancel and slots:**
    - cancel sends `FILE_CANCEL {reason: user_cancelled}`, and the row goes;
    - a 5th send waits for a slot.
  - **Progress:**
    - done rows go after 1.5 s;
    - speed and ETA appear after 2 chunks.
- [ ] **Implement.** Inbound bytes go into one `Uint8List(size)`, never a chunk list. Outbound reads the clip's content once.
- [ ] Commit `feat(flutter): file transfer, with failures that say why`.

### Task 9: The Pair view

**Files:**
- Create: `lib/panel/pair_view.dart`, `lib/ui/qr_view.dart`
- Modify:
  - `pubspec.yaml` (`qr`);
  - `lib/panel/panel_model.dart` (`PanelScreen.pair`, `openPair()`, `closePair()`, Esc);
  - `lib/panel/keymap.dart`;
  - `lib/panel/palette.dart` ("Pair a phone…");
  - `lib/panel/panel_view.dart`;
  - `lib/panel/footer.dart` (the view's actions).
- Test: `test/panel/pair_view_test.dart`

**Interfaces:**
- Consumes: `SyncService.pairing`, `beginPairing`, `cancelPairing` (Task 6).
- Produces: `PanelCallbacks.pair` (it exists; M5 sets it), and `QrView(String data, {double size = 256, bool dim = false})`.

- [ ] **Tests:**
  - **Opening:** from Ctrl K "Pair a phone…", the empty state's button and the footer's Pair.
  - **Waiting:**
    - the tile's modules equal `QrCode.fromData(json, QrErrorCorrectLevel.M)`;
    - the three steps;
    - "Waiting for your phone · expires 0:59" ticks;
    - the short code doesn't show; the host line does.
  - **Expired** at 60 s: "That code timed out" and the hint naming TCP port 43117. Ctrl R gives a new code (a new `qr_id`).
  - **Failed:** "Couldn't start pairing" with the reason; Ctrl R retries.
  - **Paired:**
    - "Paired with Pixel 8";
    - ↵ → the list;
    - F2 → Settings → Devices with that phone's field editing.
  - **Leaving:** Esc while waiting calls `cancelPairing` and returns.
  - **Another phone:** with one paired, the title is "Pair another phone". A paired phone reconnecting doesn't change the view.
  - **Vertical:** the blocks stack.
- [ ] **Implement.**
- [ ] Commit `feat(flutter): the Pair view`.

### Task 10: The phone in the panel: the caption, Send and delivery

**Files:**
- Create: `lib/panel/sync_caption.dart`
- Modify:
  - `lib/panel/footer.dart` and `incognito_banner.dart` (`PausedCaption` + the phone);
  - `lib/panel/panel_callbacks.dart`;
  - `lib/panel/keymap.dart` (Ctrl Shift S);
  - `lib/panel/cards/hover_bar.dart`, `cards/stage.dart`, `layouts/interactions.dart`;
  - `lib/panel/context_menu.dart` (the "Send to ›" submenu);
  - `lib/panel/palette.dart`, `multi_footer.dart`;
  - `lib/panel/layouts/spotlight.dart`;
  - `lib/panel/shortcuts_sheet.dart`.
- Test: `test/panel/sync_caption_test.dart`, `test/panel/send_test.dart`

**Interfaces:**
- Produces: `PanelCallbacks` gains or changes:
  ```dart
  final Future<SendResult> Function(int id, {String? deviceId})? send;   // was void Function(int)
  final List<({String deviceId, String name, bool connected})> Function()? phones;
  final Delivery? Function(int id)? delivery;
  final SyncCaption Function()? caption;   // sealed: Paused · Pairing · Failure · Connected · Offline · None
  final VoidCallback? retrySync, devices;
  ```
  `sendLabel` goes; labels are made from `phones()`.

- [ ] **Tests:**
  - **The caption:**
    - every state's dot, copy and link from Call 11;
    - Pair opens the Pair view;
    - Retry calls `retrySync`;
    - the text opens Devices;
    - "synced 2 s ago" re-ticks every 5 s;
    - paused with a connected phone reads "Capture paused · Pixel 8 connected".
  - **Ctrl Shift S** sends the selected clip and toasts:
    - "Sent to Pixel 8";
    - "Queued for Pixel 8 · it's offline";
    - for a masked clip, the refusal;
    - with no phone, "No phone paired" with the action Pair.
  - **Surfaces:**
    - the hover bar and stage read "Send to Pixel 8", with " · up to 10 MB" on images and files;
    - none on secrets.
  - **Menu** (P11-14):
    - one phone → "Send to Pixel 8 Ctrl Shift S";
    - two → "Send to ›", with "connected" and "offline · queue", and choosing one sends to it.
  - **Palette:** "Send to <each phone>", "Pair a phone…", and "Retry sending to Pixel 8" while waiting.
  - **Multi-select** (P04-15): "Send to phone Ctrl Shift S" sends the chosen syncable clips, then toasts "Sent 3 of 4 to Pixel 8".
  - **Spotlight:** the Phone row's six states; "Retry sending Ctrl Shift S" while waiting or failed.
  - **The sheet:** "Phone and codes" lists "Send to phone Ctrl Shift S" and "Pair a phone Ctrl K".
- [ ] **Implement.**
- [ ] Commit `feat(flutter): the sync caption, Send to phone, and delivery in the panel`.

### Task 11: The transfers pane

**Files:**
- Create: `lib/panel/transfers_pane.dart`
- Modify:
  - `lib/panel/panel_view.dart` (the body row);
  - `lib/panel/strip.dart` (the thumb's left 472 when shown);
  - `lib/panel/palette.dart` ("Cancel sending <name>", "Retry sending <name>").
- Test: `test/panel/transfers_pane_test.dart`

- [ ] **Tests:**
  - **Header:** "2 of 4 slots in use · 1 waiting".
  - **Rows:**
    - the glyph, name, "6.1 of 9.4 MB · 3 s left", the bar's fraction and "to Pixel 8";
    - × cancels;
    - a failed row shows its reason, "· to Pixel 8" and Retry;
    - "Sent · 9.4 MB" goes after 1.5 s.
  - **Where it shows:**
    - not with no rows, nor in Settings, edit, colour, Pair or Codes;
    - in Vertical, rows stack above the footer;
    - the strip's width is the panel minus 460.
  - **Toasts** sit above the footer and never cover the pane (P12-09).
  - **Esc** hides the panel and never cancels (PX-21 ~).
  - **Ctrl K** "Cancel sending X" cancels.
- [ ] **Implement.**
- [ ] Commit `feat(flutter): the transfers pane`.

### Task 12: Settings → Devices, and General's phone switches

**Files:**
- Create: `lib/settings/devices_section.dart`
- Modify: `lib/settings/sections.dart` (`SettingsDeps.sync`; Devices between Layout and Actions), `lib/settings/general_section.dart`
- Test: `test/settings/devices_section_test.dart`, `test/settings/general_test.dart`

- [ ] **Tests:**
  - **Phones:**
    - the order;
    - "Android 15 · Clippy 0.4.0", else "Android";
    - the paired date;
    - the key "3F2A 9C1B", or "no key yet";
    - each state, including "Refused: …".
  - **Rename** (F2):
    - ↵ or blur saves the local label;
    - Esc reverts;
    - blank clears it, and the phone's own name shows.
  - **Unpair** (Del): it asks; Del or ↵ unpairs (UNPAIR is sent); Esc keeps.
  - **Pair:**
    - the button reads "Pair a phone" or "Pair another phone";
    - the notes: the address, port in use, no Avahi.
  - **General:**
    - "Auto-sync to phone" and "Accept clips from phone" save `auto_sync_outgoing` and `auto_sync_incoming`;
    - the next message reads them.
- [ ] **Implement.**
- [ ] Commit `feat(flutter): Settings → Devices`.

### Task 13: Wire, verify, evidence

**Files:**
- Modify:
  - `lib/main.dart`;
  - `lib/app/args.dart` (`--sync-probe`, `--sync-host`, `testFlagGuard`);
  - `tool/mem/run.sh` (`--paired`: `session.sh --net`, a paired row in the fixture from `seed_sync_db.dart`, the app with `--sync-host 127.0.0.1 --sync-probe`, and `fake_phone.dart idle` connected throughout);
  - `tool/mem/README.md`.
- Create: `lib/sync/sync_probe.dart`
- Test: `test/app/args_test.dart` (the new flags refuse to run outside isolation)

- [ ] **Wire** `lib/main.dart`:
  - **Start:** `SyncService` after the DB; `start()` (no server unless paired); the outbox purge.
  - **New captures:** `onNewClip` runs sound, notification, panel, `sync.onLocalClip`, then the link preview (v0.4.2's order; the pipeline prunes after). This closes P01-18.
  - **Phone clips:** `onRemoteClip` re-lists the panel and starts the link preview. Phone clips never prune (P02-18).
  - **Theme:** `settings.onApplied` and the platform-brightness listener call `pushTheme`.
  - **Panel:** the `PanelCallbacks` from Tasks 9–11.
  - **Quit:** `stop()`.
  - **Test-only flags:** `--sync-probe <dir>` and `--sync-host <ip>`, in `args.dart` and `testFlagGuard`. The probe implements Task 2's directory contract and never logs the QR.
- [ ] **Run everything:**
  - `flutter test` and `flutter analyze`;
  - every existing `tool/it` loop, unchanged;
  - `tool/it/sync.sh` against the release build, under `session.sh --net`. Diff it with the Electron transcript: every difference names a Call;
  - the four memory gates and `tool/mem/run.sh --paired` (plus `--mesa`), alone, recorded in `tool/mem/README.md`.
- [ ] **The real phones** (the owner, on a test profile on their network; agents don't):
  - pair phone 0.3.1 and `mobile/` 0.4.0;
  - text both ways;
  - an image and a PDF both ways;
  - Wi-Fi off mid-send (the caption warns, then delivers);
  - re-pair (no duplicate on the phone);
  - unpair.
- [ ] **Evidence:**
  - "M5 evidence (plan 5)" for all 36 rows;
  - the roadmap's changed-on-purpose rows for Calls 1, 2, 4–12;
  - the earlier rows' "→ M5" parts below;
  - M7's packaging note (`avahi-daemon` Recommends; `libsodium23` serves sync too);
  - `shared-protocol/README.md` rewritten to the wire table;
  - `roadmap_check.py`.
- [ ] Commit `feat(flutter): M5 wired in; the wire replayed against v0.4.2; evidence and memory gates`.

## Row dispositions (36 rows)

| Task | Rows |
|---|---|
| 1 | P11-02 ~ (a stable identity id and key; the default route's address), P11-04 ~ (computed, not shown: no phone can enter it), P11-23 = |
| 3 | P11-22 ~ (and secret-looking clips), P11-24 ~ (the identity is now used by the QR) |
| 4 | P11-07 ~ (unkeyed sessions are limited and closed; no re-keying; no compression, as `ws`) |
| 5 | P11-08 ~ (published through Avahi; same name, type, port and TXT) |
| 6 | P11-05 ~ (only a pending-keyed session pairs; the label is kept; os and version recorded), P11-06 =, P11-09 ~ (a signature is required once a key is stored; the id must match the key; refusals close and show), P11-16 =, P11-17 ~ (the session's phone; closes it; the server stops with none left), P11-25 ~ (dead: not carried) |
| 7 | P11-10 ~ (THEME first; the backfill to that phone only; secrets skipped), P11-11 ~ (to the requester only), P11-12 ~ (secret-looking clips never go; the >4 KB preview-only quirk kept), P11-13 =, P11-19 ~ (one queued row per clip and phone; delivery tracked), P11-20 ~ (in-flight sends that fail go back to the outbox), P11-21 ~ (also after each HELLO; Bone sends no accent; Auto resolves to oled) |
| 8 | P12-02 ~ (file clips keep their name), P12-03 ~ ("up to 10 MB" at Send; no "100 MB"), P12-04 ~ (tagged with its phone; a native thumbnail; offers checked), P12-07 ~ (failed rows with reasons and Retry), P12-08 ~ (fixed: to the chosen phone only) |
| 9 | P11-01 ~ (v2's Pair view, no typed code; Ctrl K, the footer, the empty state and Devices; Ctrl R), P11-03 ~ (closed sockets; the hint names TCP 43117; the start errors say why) |
| 10 | P11-14 =, P11-18 ~ (v2's caption states and copy; the warning state with Retry), P12-01 ~ (Ctrl Shift S; text sends in full; v2's toasts), P14-13 ~ ("No phone paired · Pair"), P04-15 ~ (every syncable chosen clip, text included) |
| 11 | P12-05 ~ (v2's transfers pane; speed and ETA kept), P12-06 ~ (× and Ctrl K; Esc no longer cancels), P12-09 ~ (the pane sits in the body; toasts never cover it) |
| 12 | P11-15 ~ (v2's Devices: the paired date, key fingerprint, refusals; F2 and Del) |

**Earlier rows whose "→ M5" part this plan finishes** (Task 13 updates their evidence):
- P01-18 (the sync step);
- P02-18 (phone clips don't prune);
- P03-26 and P03-27 (Send in the hover bar and the menu);
- P03-33 (the pair view);
- P06-02 (the caption's phone part);
- P06-05 (phone clips and files during incognito);
- P14-08 (the sheet's phone keys);
- P14-10 (Pair on first run);
- PX-21 (Esc and transfers);
- PX-23 (Devices);
- PX-40 (the accent pushed to the phone);
- PX-52 and PX-53 (the switches and their reads).

## Rulings made while building (from the ledger)

- Task 2: Ruling: the steps live in tool/it/sync_driver.py (Python, run with -I) behind tool/it/sync.sh, and it seeds the DB itself with sqlite3 after the host made the schema; no seed_sync_db.dart — cost if wrong: none, the same rows.
- Task 2: Ruling: tool/it/fake-avahi.js moves to Task 5, with the Avahi advertiser it fakes; the Electron host records bonjour's publish instead of sending it (the namespace has only lo).
- Task 2: Found in v0.4.2: a stranger holding a used QR's PSK makes v0.4.2 "heal" the paired phone's row (one with a 32-byte pubkey) to the stranger's id before refusing its signature. Flutter heals only keyless legacy rows; step 8 checks the row stays.
- Task 2: The v0.4.2 baseline (tool/it/fixtures/sync-electron-v0.4.2.txt): secrets sync; refusals (bad signature, skew) leave the socket open; no signature with a stored key is accepted; a paired phone reconnecting while a code waits loses its PSK to the code's; a damaged inbound file is silent; os is empty at pairing.
- Task 3: Ruling: the v0.4.2 fixture rows are written in the tests with v0.4.2's own statements on the same file (sqlite3), not a binary fixture DB; deletePairing also drops that phone's outbox rows (v0.4.2 left them to the 24 h purge) — cost if wrong: none.
- Task 4: Ruling: backpressure is measured where the socket takes bytes (GuardedSocket counts what Socket.addStream pulls, which it does only as the OS accepts them), not with a StreamController bound by addStream: dart:io's WebSocket buffers without limit in front of the socket and never paused that stream (the test passed with nothing bounded). A frame counts as written once its wire bytes are taken; `writable` waits while 2+ are out. The test now also asserts the sender really waited. Session.close never meets a bound sink — cost if wrong: none.
- Task 4: Ruling: a 9th unkeyed connection gets HTTP 503 before the upgrade (cheaper than upgrading and closing); fromUpgradedSocket takes the GuardedSocket, so no fallback was needed.
- Task 6: Ruling: envelopes other than HELLO are ignored until the session's HELLO is accepted (v0.4.2 dispatched them on any keyed session); every phone sends HELLO first — cost if wrong: a phone that doesn't would sync nothing until it does.
- Task 6: Ruling: the refusal for a HELLO naming another id with a keyed row reads "Refused: a phone using <label>'s key called itself something else. Pair it again."; a missing signature reads as a key mismatch.
- Task 7: Observed, not assumed: dart:io reads closeCode 1001 after a ping timeout and 1000 after the phone's own close; Session.peerClosed rests on that (test prints both).
- Task 7: Ruling: the drain skips what the backfill just carried (v0.4.2 sent such clips twice), watching it in the window instead; the delivery state for a queued clip is WaitingFor (Waiting is the pairing state); retry() returns the message to show — cost if wrong: none.
- Task 7: Ruling: the drain's only error in Flutter is the phone going away mid-drain (bump, stop), which the tests don't provoke; a NULL or hidden clip's row is removed.
- Task 8: Ruling: an invalid inbound offer or chunk is answered with FILE_CANCEL reason "invalid" (phones drop the transfer on any cancel); slots are counted for outbound sends, and an inbound transfer runs at once — cost if wrong: a 5th inbound transfer isn't queued.
- Task 8: Found: after our close a dart:io WebSocket still reads open but its sink refuses add; Session.send now checks our own close first.
- Task 9: Ruling: the Pair view draws its own key line ("New code Ctrl R · Back Esc" / "Done ↵ · Rename F2") at its foot; the footer's sync caption joins it with Task 10. F2 sets Settings' section to devices and leaves PanelModel.renameDeviceRequest for Devices (Task 12) — cost if wrong: none.
- Task 10: Ruling: with two or more phones the menu and Ctrl K list a row per phone ("Send to Tab", note "offline · queue") instead of a "Send to ›" submenu: the same choice without a submenu component — cost if wrong: a submenu later.
- Task 10: Ruling: Spotlight's secondary stays "Send to Pixel 8" while a clip waits or failed (Ctrl Shift S sends it again); the caption's Retry and Ctrl K "Retry sending to …" drain the outbox. retrySync returns the message to toast.
- Task 10: The multi footer's "Pasted in the order shown" gives way (Flexible) now that Send joins its row.
- Task 11: Ruling: Transfer.forTest and Transfers.debugShow (@visibleForTesting) let the pane's tests show rows without sockets; the transfer flows themselves are tested in test/sync/transfers_test.dart. Done rows' 1.5 s lifetime is tested there.
- Task 11: Found: SyncService.dispose stopped the server asynchronously and the stop then notified a disposed notifier; late notifies are now quiet.
- Task 12: Ruling: F2 and Del act on the selected phone (a click selects; the first by default); General's "Phone" group shows when sync exists; the Devices tests live in test/settings/devices_section_test.dart with General's switches (no separate general_test change).
- Task 13: The wire replayed: tool/it/sync.sh passes against the release build (full run, the 61 s expiry included); every difference from v0.4.2's transcript names a Call (tool/it/fixtures/sync-diff.md).
- Task 13: Ruling: no seed_sync_db.dart for the gate either; run.sh --paired seeds the fixture with python (a keyless paired row, a 10 MiB file clip) and connects tool/it/fake_phone.dart throughout; CLIPPY_MEM_NO_TRANSFER=1 leaves the transfers out (an A/B knob).
- Task 13: Found by the gates: every card, the stage and the caption called sync.phones(), a SQL read, on each build: about 7 MB at rest on NVIDIA (same-session A/B against M4). phones() is now cached per change; NVIDIA r8 254. The native heap is trimmed after each transfer (fresh-hidden on Mesa paired 138 → 126).
- Task 13: Open for the owner: Mesa with a phone paired reads 184–203 at r8 (budget 190) and swings ~15 MB a run; NVIDIA legacy 261 (plan 3's edge). Every loop passes except clipboard.sh's decode-memory line (varies by run, as before).
- Final review (fresh agent): 1 critical (before the upgrade, dart:io's HttpServer buffered up to 1 MiB of headers per connection with no connection cap: 40 unfinished heads cost 363 MiB; a listed or repeated Connection header threw and left the socket open), 5 important (a phone back on a new socket before the old one timed out had its sends swallowed by the stale session; a recorded HELLO could be replayed; "waiting" counted from the last HELLO; a repeated transfer id broke the pane until restart; waiting sends held their bytes), 9 minor. All fixed (6055db3, e0d308a), with tests for each.
- Fix pass: Ruling: keyless legacy rows (v0.1's) send no nonce, so a replayed HELLO for one can't be told apart; the phone's first HELLO stores its key, after which nonces are checked — cost if wrong: a window until that phone's first connect after upgrading.
- Fix pass: Ruling: an outbound file whose phone goes mid-way goes back to the outbox and its row goes (it starts again on reconnect); an inbound one fails (the phone offers it again).
- Fix pass: Ruling: a replayed HELLO is closed quietly (1008) without a "Refused" on the real phone's Devices row; superseded sessions close with 1001.

## Outcome

- **Built:** Tasks 1–13 (e7d00e0..15c9c0a), then the final-review fix pass (6055db3, e0d308a), on `feat/flutter-desktop`.
- **The wire:**
  - `tool/it/sync.sh` passes against the fixed build, and its transcript is unchanged.
  - Every difference from v0.4.2's transcript names a Call (`tool/it/fixtures/sync-diff.md`).
  - The fix pass's behaviour (bounded requests, a reconnect replacing a stale session, replays refused) is in that file's second table, and tested in `test/sync/`.
- **Gates:** with plan 6's arena fix (d527155), NVIDIA paired is r8 254 and Mesa paired r8 183. Both pass (Mesa paired read 184–203 before it).
- **For the owner:** the real-phone run (phone 0.3.1 and `mobile/` 0.4.0 against 0.5 on a LAN), roadmap "Carried from plan 5".
