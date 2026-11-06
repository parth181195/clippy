# Flutter desktop M4: two-factor codes — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Every v0.4.2 2FA capability in the Flutter app, reading and writing v0.4.2's own secrets:
- the Codes segment, with code cards, next codes, masking and auto-clear;
- add by `otpauth://` link or by hand;
- Ente Auth import, plain or encrypted;
- the Manage list, and Settings → Two-factor codes.

**Architecture:**
- **Codes service:** `lib/codes/` holds the OTP maths, the `otpauth://` parser, Ente's formats and the service over `otp_codes`. It's the only code that ever sees a secret; the panel gets metadata and generated codes.
- **Secrets:** stored the way Electron's `safeStorage` stores them on Linux (Chromium os_crypt `v11`), with the key held by the Secret Service.
- **Crypto:** AES-CBC goes through `libcrypto.so.3`, and Ente's Argon2id and XChaCha20-Poly1305 through `libsodium.so.23`. Both use small FFI bindings, and decryption runs in a separate isolate.

**Tech Stack:** Flutter 3.41 Linux, `dbus` (Secret Service), `dart:ffi` (OpenSSL, libsodium), `sqlite3`.

**Spec:**
- `docs/superpowers/specs/2026-11-05-flutter-desktop-design.md` §5.2 ("2FA secrets keep Electron's format, both ways");
- the inventory's P09 rows and PN-14;
- brief §4A item 10 and §4D;
- Panel v2 tokens and primitives (`docs/superpowers/specs/2026-11-06-design-extract.md`).
- The Codes screens have no design frame. They are designed here, in v2's language (plan 2a's ruling: Claude designs the missing screens from the brief).

## Global Constraints

Plan 3's Global Constraints apply unchanged, plus:
- **A secret never leaves `lib/codes/`.** Not into logs, clips, the sync outbox, toasts or the widget tree. Generated codes go into the widget tree only.
- **A pasted or copied code is never a clip** (P09-08): the paste goes out as Clippy's own write.
- **New native dependencies** need Debian packaging: `libsodium23` and `libssl3`, recorded for M7.

## Calls made for this plan **[my call]**

1. **safeStorage compatibility (Linux).** v0.4.2's Electron app name is `clippy` (its userData is `~/.config/clippy`).
   - **Key item:** the Secret Service item with schema `chrome_libsecret_os_crypt_password_v2` and `application` = `clippy`, else `Clippy`, else the v1 schema `chrome_libsecret_os_crypt_password`. Its secret is the password.
   - **Encryption:** key = PBKDF2-HMAC-SHA1(password, `saltysalt`, 1 iteration, 16 bytes). Blobs are `v11` + AES-128-CBC with a 16-space IV and PKCS#7 padding.
   - **No item:** if none exists, 0.5 creates one with v0.4.2's schema and attributes, and a random password (base64 of 16 random bytes), so v0.4.2 can read 0.5's codes too.
   - **No keyring** (no Secret Service, or it can't unlock) means no keyring, as v0.4.2's `basic_text`: "No system keyring — codes can't be stored". Add and Import are disabled (P09-24, PN-14). `v10` blobs (Chromium's hard-coded key) are read but never written.
   - **A secret that can't be decrypted** shows "Needs re-import", not "------" (roadmap: P09-25).
2. **Codes keys follow Panel v2** (typing always searches; roadmap row PX-18/PX-20):

   | Action | Key |
   |---|---|
   | Move | ← → |
   | Paste the code | Enter (Shift+Enter or a terminal sends Ctrl+Shift+V) |
   | Copy | Ctrl C, when the search has no selection |
   | Pin | Ctrl Shift P |
   | HOTP next | Ctrl N |
   | Mask for this session | Ctrl M |
   | Add | Ctrl Shift A |
   | Import | Ctrl Shift O |
   | Manage | Ctrl Shift E |
   | Out | Esc clears the search, then leaves Codes |

   v0.4.2's single letters (P, N, M, I) become these chords. Ctrl+K lists them all.
3. **The Codes segment** is the header's third tab, All / Favourites / Codes (X§3.1), and Alt cycles all three. It holds a horizontal row of code cards, 248 × 232:
   - **Top:** the issuer tile (a monogram in a hashed colour from v0.4.2's palette), issuer, account, and a kind word for HOTP or Steam.
   - **Code:** mono 34/600, grouped 3+3 or 4+4.
   - **Timer:** a 2 px countdown bar under the code (v2 avoids rings) and "Ns", in `--warnt` under 5 s, with the next code at 13 mono `--t3` then.
   - **Bottom:** quiet tags, and a pin glyph.

   The selected card takes the stage's inversion. The body under the header holds:
   - **the note bar** (P09-18): "Generated on this computer · never saved to history or sent to your phone", with Manage and Import;
   - **the footer:** "x of y codes", and while auto-clear runs, "Clipboard clears in Ns".
4. **Masking** (P09-10):
   - Off by default. When on, every card but the selected one shows `••• •••` and "Select to reveal".
   - Ctrl M flips it for the session.
   - Screen sharing forces it on, with "Masked: screen sharing" in the note bar.
5. **Ente import:**
   - **Decryption:** libsodium `crypto_pwhash` (Argon2id 1.3) with the file's own ops and mem limits, refused above 1 GiB. Then `crypto_secretstream_xchacha20poly1305` pulls the stream with the file's header.
   - **Isolate:** both run in a separate isolate with a 60 s timeout, and Cancel kills it.
   - **Pending:** decrypted items stay in that flow's state until Import, Cancel or 10 minutes, then they're dropped.
   - **Files:** 4 MB at most, `.json` or `.txt`. The panel's own file chooser is a minimal list in the flow (a path field plus the recent Downloads `.json`/`.txt` files), since GTK's file dialog would steal the panel's focus and hide it. Drop and paste (Ctrl+V of the file's text) work too.
6. **Settings → Two-factor codes** (P09-38): the code count and pinned count, Manage list →, Import file…, Add code…, and toggles for Clear clipboard 30 s after a paste, Mask codes and Show next code. The open-codes chord stays in Settings → Shortcuts. The section sits between Exclusions and Layout.
7. **D-Bus `OpenCodes` and its chord** open the panel straight into Codes (P09-02).

## Review Focus

1. **A wrong or truncated Ente file, a wrong password, a huge memLimit, or a 30 s decrypt.** Each gets a clear message, with no crash and no stuck isolate (Task 6 tests).
2. **A Secret Service that's locked, absent or answers slowly.** Codes say "No system keyring" rather than hang the panel (Task 2 tests with a fake service).
3. **A v0.4.2 database with codes encrypted by Electron.** The same key decrypts them, and a code added by 0.5 decrypts with the same algorithm as Chromium's (Task 2 vector test).
4. **The clipboard after a code paste.** It's cleared after 30 s only if it still holds that code, and the code is never captured (Task 3 test with the fake clipboard).
5. **The period boundary.** The code and the "Ns" agree at t = 29.999 s, and the next code shows only in the last 5 s (Task 1 tests).

---

### Task 1: OTP maths and the `otpauth://` parser

**Files:**
- Create: `lib/codes/otp.dart`, `lib/codes/otpauth.dart`
- Test: `test/codes/otp_test.dart`, `test/codes/otpauth_test.dart`, ported from `desktop/electron/totp/otp.test.ts` and `otpauth.test.ts` (same vectors: RFC 4226 and RFC 6238 SHA1/256/512, Steam)

**Interfaces:**
- Produces:
  ```dart
  enum OtpKind { totp, hotp, steam }  enum OtpAlgorithm { sha1, sha256, sha512 }
  class OtpParams { kind, algorithm, digits, period, counter, secret(base32 String) }
  String generate(OtpParams p, int nowMs);  int secondsRemaining(int period, int nowMs);
  Uint8List base32Decode(String s);  // lenient: case, spaces, hyphens, padding
  ParsedOtp parseOtpauth(String uri);  // throws FormatException with v0.4.2's messages
  ```

- [ ] **Tests:** the ported vectors and the parser cases:
  - raw `#`, spaces and `%` in labels;
  - issuer from the parameter or the label;
  - Ente's legacy `Algorithm.sha256`, the `Issuer&period=30` glitch and double-encoded `codeDisplay`;
  - rejects an unknown type, algorithm or digit count (P09-13, P09-14, P09-20).
- [ ] **Implement:** a port, with HMAC from `package:crypto`.
- [ ] Commit `feat(flutter): OTP codes and otpauth links`.

### Task 2: Secrets in v0.4.2's format

**Files:**
- Create: `lib/codes/secret_service.dart` (a D-Bus Secret Service client), `lib/codes/safe_storage.dart`, `lib/codes/native/openssl.dart` (FFI: AES-128-CBC)
- Test: `test/codes/safe_storage_test.dart` (a fake Secret Service on a private `DBusServer`)

**Interfaces:**
- Produces:
  ```dart
  class SafeStorage {
    static Future<SafeStorage> open({DBusClient? bus});  // finds or creates the key item
    bool get available;  String get backend;  // 'gnome_libsecret' or 'none'
    Uint8List encrypt(String plain);  String decrypt(Uint8List blob);  // v11; v10 read-only
  }
  ```

- [ ] **Tests:**
  - **Vector:** `decrypt` reads a `v11` blob made with `openssl enc -aes-128-cbc` and Python's PBKDF2 for a known password; a round trip works; a `v10` blob decrypts with Chromium's `peanuts` key.
  - **Item lookup:** the v2 schema with application `clippy`; else a new item with those attributes; a locked collection is unlocked over D-Bus.
  - **No service:** absent means `available == false`.
- [ ] **Implement.**
- [ ] Commit `feat(flutter): secrets in Electron's safeStorage format`.

### Task 3: The codes service

**Files:**
- Create: `lib/codes/codes_service.dart`
- Modify:
  - `lib/data/clippy_db.dart` (the `otp_codes` queries);
  - `lib/paste/paste_service.dart` (`pasteCode`, `copyCode` as own writes, and the 30 s auto-clear that clears only while the clipboard still holds the code).
- Test: `test/codes/codes_service_test.dart`

**Interfaces:**
- Produces:
  ```dart
  class CodesService extends ChangeNotifier {
    List<CodeEntry> list(); List<CodeNow> now(int nowMs); String? codeFor(int id, int nowMs);
    String? hotpNext(int id); int add(CodeInput c); bool isDuplicate(...);
    void setPinned(int id, bool v); void rename(int id, String issuer); void reorder(List<int> ids); void delete(int id);
  }
  ```

- [ ] **Tests:**
  - order (pinned, position, issuer A–Z);
  - "Needs re-import" for an undecryptable secret;
  - duplicates refused with "This code is already in Clippy." (P09-22);
  - `last_used_at` stamped;
  - **paste:** a pasted code isn't captured, and the clipboard clears after 30 s only if it still holds that code (fake clock, fake clipboard; P09-06–P09-09).
- [ ] **Implement.**
- [ ] Commit `feat(flutter): the codes service`.

### Task 4: The Codes segment

**Files:**
- Create: `lib/codes/codes_view.dart`, `lib/codes/code_card.dart`
- Modify:
  - `lib/panel/panel_model.dart` (`PanelTab.codes`);
  - `lib/panel/header.dart` (the third tab, with its count);
  - `lib/panel/keymap.dart`;
  - `lib/panel/footer.dart`;
  - `lib/main.dart` (`OpenCodes`, the chord).
- Test: `test/codes/codes_view_test.dart`

- [ ] **Tests:**
  - **Opening:** the tab and Alt open it; D-Bus `OpenCodes` lands there (P09-01, P09-02).
  - **Cards and timing:**
    - cards group digits 3+3 and 4+4;
    - "Ns" turns warn under 5 s, with the next code then (P09-03–P09-05).
  - **Paste and copy:**
    - Enter pastes, and the card says "Pasted into <App> · not saved to history" for 8 s;
    - Ctrl C copies (P09-06, P09-07).
  - **Other keys:** Ctrl Shift P pins (P09-11); Ctrl N on HOTP advances "counter #N" (P09-12).
  - **Search:** filters by issuer, account and tags, with "x of y codes" (P09-15).
  - **Esc** clears the search, then leaves (P09-16).
  - **Masking:** the setting and Ctrl M mask, screen sharing forces it, and the selected card reveals (P09-10).
  - **Empty and note:** the empty state with Import and Add (P09-17), and the note bar (P09-18).
- [ ] **Implement.**
- [ ] Commit `feat(flutter): the Codes segment`.

### Task 5: Add a code

**Files:**
- Create: `lib/codes/add_code_view.dart`
- Test: `test/codes/add_code_test.dart`

- [ ] **Tests:**
  - **Link:** pasting an `otpauth://` link previews issuer, account, kind, digits, period, algorithm and the live code, with errors inline (P09-19).
  - **By hand:** issuer, account, a base32 secret, kind, digits 6/7/8 (5 for Steam), 30 or 60 s, SHA1/256/512 (P09-21).
  - **Keys:** Enter adds; Esc cancels.
  - **Refusals:** a duplicate is refused; with no keyring the form says so and is disabled (P09-24).
- [ ] **Implement.**
- [ ] Commit `feat(flutter): add a code`.

### Task 6: Import from Ente Auth

**Files:**
- Create:
  - `lib/codes/ente.dart` (formats: encrypted JSON, plain JSON, otpauth lines, share links);
  - `lib/codes/native/sodium.dart` (FFI: `crypto_pwhash`, the secretstream pull);
  - `lib/codes/import_view.dart` (the four steps).
- Test: `test/codes/ente_test.dart`, ported from `desktop/electron/totp/ente.test.ts`, including its encrypted fixture; `test/codes/import_view_test.dart`

- [ ] **Tests:**
  - **Detection:** the four inputs are told apart, and a share link is explained, not imported (P09-28).
  - **Decryption:** the encrypted fixture decrypts in an isolate; a wrong password says so; a memLimit over 1 GiB is refused; the 60 s timeout and Cancel stop the isolate (P09-29).
  - **Review:** counts for trash, already in Clippy and unreadable, with select all or none (P09-30).
  - **Import keeps** pinned, tags, note and order (P09-31).
  - **Pending:** dropped after 10 minutes or on leaving (P09-32).
  - **Done:** "Delete export file" removes only that regular `.json`/`.txt` file (P09-33).
  - **Steps and Esc:** the stepper, and Esc steps back (P09-34).
  - **Files:** over 4 MB is refused (P09-27).
- [ ] **Implement.**
- [ ] Commit `feat(flutter): import from Ente Auth`.

### Task 7: Manage, and Settings → Two-factor codes

**Files:**
- Create: `lib/codes/manage_view.dart`, `lib/settings/codes_section.dart`
- Test: `test/codes/manage_test.dart`, `test/settings/codes_section_test.dart`

- [ ] **Tests:**
  - **Manage** (P09-35):
    - rename with F2 (Enter or blur saves, Esc aborts);
    - pin;
    - reorder with Alt+↑/↓;
    - delete with Del, then Del or Enter to confirm;
    - each row shows "TOTP · 30s", "HOTP" or "Steam".
  - **From Settings:** opening Manage, Add or Import there returns to Settings on Esc (P09-37).
  - **The section:** counts, links and the three toggles (P09-38).
  - **Lists reload** after every change (P09-39).
- [ ] **Implement.**
- [ ] Commit `feat(flutter): manage codes, and Settings → Two-factor codes`.

### Task 8: Wire, verify, evidence

- [ ] **Run everything:**
  - `flutter test` and `analyze`;
  - every `tool/it` loop;
  - `tool/it/codes.sh` (new), under `session.sh` with a `gnome-keyring-daemon` started inside the session. It checks an import of the plain fixture, a code paste that's never stored, and the Secret Service item's attributes;
  - the four memory gates, alone.
- [ ] **Evidence:**
  - "M4 evidence (plan 4)" for all 41 rows;
  - the roadmap's changed-on-purpose rows for Calls 2–5;
  - M7's packaging note gets `libsodium23` and `libssl3`.
- [ ] Commit `feat(flutter): M4 wired in; evidence and memory gates`.

## Row dispositions (41 rows)

| Task | Rows |
|---|---|
| 1 | P09-13 =, P09-14 =, P09-20 = |
| 2 | P09-23 =, P09-24 =, P09-25 ~ ("Needs re-import"), PN-14 ~ (no keyring = no Secret Service) |
| 3 | P09-06 =, P09-07 =, P09-08 =, P09-09 =, P09-22 =, P09-40 = |
| 4 | P09-01 ~ (the Codes tab), P09-02 =, P09-03 =, P09-04 ~ (v2 card, bar not ring), P09-05 =, P09-10 ~ (Ctrl M), P09-11 ~ (Ctrl Shift P), P09-12 ~ (Ctrl N), P09-15 =, P09-16 ~ (chords), P09-17 =, P09-18 = |
| 5 | P09-19 =, P09-21 ~ (all parser digits offered) |
| 6 | P09-26 =, P09-27 ~ (in-flow chooser), P09-28 =, P09-29 =, P09-30 =, P09-31 =, P09-32 =, P09-33 =, P09-34 = |
| 7 | P09-35 ~ (chords), P09-36 ~ (keys work), P09-37 =, P09-38 =, P09-39 = |

## Rulings made while building (from the ledger)

- Task 2: Ruling: if v0.4.2's key item stays locked (its unlock needs the desktop's prompt), there's no keyring for this session — never a second key item, which would split codes between two keys — cost if wrong: on a locked keyring codes can't be used until it's unlocked and Clippy restarts. Note: plan 3 Global Constraints say "never touch the keyring"; codes.sh will run its own gnome-keyring-daemon inside the isolated session.
- Task 6: Ruling: drop isn't supported (Flutter needs a plugin for file drops); a path field, recent ~/Downloads exports and pasted text cover choosing — cost if wrong: a desktop_drop dependency later.
- Task 7: Ruling: Alt+↑/↓ moves only within the pinned or unpinned group (the list sorts pinned first, so a move across would snap back) — cost if wrong: none; pin to cross.
- Task 8: Ruling: codes.sh drives the release build through a test-only `--codes-probe <dir>` (guarded like --clipboard-probe; logs counts, never secrets or codes), because keys can't be injected headless — cost if wrong: none outside the isolated session.
- Task 8: Ruling: the loop unlocks a throwaway login keyring (`printf it-only | gnome-keyring-daemon --unlock`); an empty password creates no default collection, which SafeStorage reports as no keyring (StateError "no default collection") — the same as a desktop without one.
- Task 8: Ruling: P09-38's open-codes chord is shown read-only in the section ("Set in Shortcuts."), per Call 6; Manage's side column lists Add and Import as clickable rows with their chords (P09-26, P09-36), since TextBtn's key hint can't shrink in 220 px.
- Task 8: Every loop passes except clipboard.sh's "decode memory handed back" (8 MB line): the M4 bundle kept 24 MB, and the M3 bundle 9 then 24 MB, so it varies by run, not build (--clipboard-probe exits before any M4 code). Native trim timing; plan 3's known flake. For the owner.
- Final review (fresh agent): 2 critical (a prompting CreateItem gave a key that was never stored; a held Del deleted codes one after another), 5 important (Argon2 unstoppable; a pasted export's lines joined; dispose threw after Cancel; a locked keyring at start read as "Needs re-import" for the session; overflow at 420), 9 minor. Fixed all critical and important, and 7 minors (57a4a61). Left: the duplicate check misses codes with no issuer (v0.4.2 has the same bug).

## Outcome

- **Built:** Tasks 1–8 (30b2aa3..51c0a5a), then the final-review fix pass (57a4a61), on `feat/flutter-desktop`. 515 tests pass, and analyze is clean.
- **Loops:** every `tool/it` loop passes, codes.sh included (the release build against a gnome-keyring inside the session), except clipboard.sh's decode-memory line, which varies by run on M3 and M4 builds alike.
- **Gates (51c0a5a, alone):** NVIDIA 247, legacy 259 (rounds 3 and 6 at 261–262: the 260 edge, as in plan 3); Mesa 170, legacy 177. All pass.
- **Evidence:** the inventory's "M4 evidence" table (29 done, 12 changed on purpose), and the roadmap's M4 changed-on-purpose rows.
- **For the owner:** a real KeePassXC or locked-at-login GNOME keyring was reproduced only with a fake service; the first real run is worth watching.

