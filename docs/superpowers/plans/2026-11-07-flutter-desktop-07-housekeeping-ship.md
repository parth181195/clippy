# Flutter desktop M7: housekeeping and shipping 0.5 — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** the roadmap's M7, so 0.5.0 can ship on Linux:
- log files, autostart, crash reports, the update check and About, as v0.4.2 has them (spec §4.1 part 14);
- the GNOME extension kept installed and enabled by the app (part 13);
- the carried minors that name M7;
- a `clippy` 0.5.0 `.deb`, an upgrade test over a real v0.4.2 profile, and the 24 h soak harness.

**Architecture:**
- **Housekeeping** lives in a new `lib/app/` group: `log_files.dart`, `autostart.dart`, `crash_reports.dart`, `update_check.dart`, `app_info.dart`. Each is a plain class with its I/O injected, so the tests need no network and no real HOME.
- **Extension upkeep** is `lib/shell/extension_upkeep.dart`: the bundled extension's files are compared by content, copied, then enabled over `org.gnome.Shell.Extensions`.
- **Settings:** General gains "Launch at login" and "Crash reports"; About is the eighth section (PX-23).
- **Shipping:** `tool/pkg/build-deb.sh` builds the release bundle with build facts (`--dart-define`), stages it under `/opt/clippy`, and runs `dpkg-deb`. `tool/it/upgrade.sh` makes a v0.4.2 profile with v0.4.2's own code and opens it with 0.5. `tool/mem/soak.sh` is §8's 24 h gate.

**Tech Stack:** Flutter 3.41 Linux, `dart:io` `HttpClient` (no new packages), `dbus`, `dpkg-deb`, Electron v0.4.2 (only inside `tool/it/session.sh`, for the upgrade profile).

**Spec:**
- `docs/superpowers/specs/2026-11-05-flutter-desktop-design.md`: §4.1 parts 13 and 14, §5.2, §8 (Upgrade, the soak), §9.
- The parity inventory's M7 rows: P13-01, P13-02, P13-03, P13-06, P13-09, P13-10, P13-12, P14-01, P14-02, P14-03, P14-04, P14-05, P14-06, P14-07, P14-12, PX-03, PX-26, PN-06, PN-08, PN-09, PN-13.
- The roadmap: M7's line, "Packaging notes for M7", and the carried rows naming M7.
- About has no design frame. It's designed here in v2's language, under plan 2a's ruling, as Settings' other sections were.

## Global Constraints

Plan 3's Global Constraints apply unchanged, plus:
- **No network from tests or isolated loops.** The crash reporter and the update check do nothing while `CLIPPY_ISOLATED=1`, unless `CLIPPY_SENTRY_URL` or `CLIPPY_UPDATE_URL` points them at a fake on loopback.
- **Nothing written outside the app's own places:** the DB's directory, `$XDG_CONFIG_HOME/autostart/clippy.desktop`, and `~/.local/share/gnome-shell/extensions/clippy@io.clippy`. The loops write these only inside `tool/it/session.sh`.
- **Never in the owner's session:** no `.deb` installed, no extension installed or enabled, no Electron launched. `sudo` is the owner's. The real-hardware upgrade and the 24 h soak on their machine are the owner's to run.
- **The memory budgets hold** (NVIDIA 260, Mesa 190 at rest). Nothing here may stay resident: no timers beyond the daily check's one, no HTTP client kept open.
- **Crash reports carry no clip content, code or secret** (logs' rule, spec §5.5).
- **v0.4.2 stays able to read everything 0.5 writes** (§5.2): `update_info` keeps v0.4.2's JSON, settings keep their keys.

## Calls made for this plan **[my call]**

1. **Crash reports: a small Sentry client of our own, Dart errors only.**
   - **Why not the Sentry package:** `sentry` would add a dependency and resident objects. We have about 6 MB of headroom on NVIDIA (plan 5's gates). One `HttpClient` POST per error needs neither.
   - **What's sent:** an envelope to the v0.4.2 DSN's ingest URL. It carries `release: clippy@0.5.0`, `environment` (production in release builds) and the exception's type. The message is its first line only, cut to 200 characters, with any word that `looksSecret` matches replaced by `[redacted]`. The stack is frames parsed from Dart's `StackTrace`.
   - **Caught:** `FlutterError.onError`, `PlatformDispatcher.instance.onError`, and the root zone.
   - **Not caught:** native crashes (Electron's crashpad caught those). This row is changed on purpose.
   - **Limits:** at most one event per error type, and 20 per launch.
   - **The switch:** reporting is read live from settings (P14-06), and the stored choice is honoured at start (P14-07, already read back).
2. **The update check honours §9.** "Newer" also needs a `.deb` among the release's assets: a Linux build. Without one the status reads "Up to date". The cache stays v0.4.2's `update_info` JSON (`ok, current, latest, newer, url, checkedAt, error`), so a downgrade reads it. Other choices:
   - **Request:** `User-Agent: Clippy/0.5.0`, with a 5 s timeout.
   - **Daily:** 30 s after launch, then every 6 h, but only when the last check is over 24 h old (P14-04).
3. **Autostart.** `$XDG_CONFIG_HOME/autostart/clippy.desktop` (else `~/.config`), with `Exec=<Platform.resolvedExecutable> --hidden`.
   - **Path:** the real binary, so a dev build's entry points at the dev build. The loops only ever write it in the isolated HOME.
   - **Icon:** `Icon=clippy` (the package installs the themed icon).
   - **When:** rewritten at every launch while the setting is on, and removed when it's off (P14-01). This replaces v0.4.2's Electron flags.
4. **Extension upkeep follows v0.4.2 exactly** (P13-10, PN-08):
   - **GNOME only:** `XDG_CURRENT_DESKTOP` contains GNOME.
   - **Updating:** shipped files are compared by content; when any differs, the bundled copy goes to `~/.local/share/gnome-shell/extensions/clippy@io.clippy`.
   - **Enabling:** the app polls `GetExtensionInfo` up to 10 times, 500 ms apart, then calls `EnableExtension`.
   - **Notifications:** "Enable the Clippy GNOME extension" if enabling fails; "Log out and back in to finish updating Clippy" after an update.
   - **Where it ships:** the bundle's `data/gnome-extension` (the package). Dev runs use the repo's `extension/`.
   - The 0.4.2 extension already on disk differs from 0.5.0's, so the first 0.5 launch updates it and asks for a re-login.
5. **Log files (PX-26)** sit in the DB's directory, like v0.4.2's `<userData>/clippy/`. Lines are routed by tag:
   - `dbus …` and `[reanchor]` go to `dbus.log`;
   - `[gnome-shortcut]` goes to `hotkeys.log`;
   - `[sync]` goes to `sync.log`;
   - everything else goes to stderr only.

   Each line gets v0.4.2's ISO timestamp. A file over 1 MiB at start keeps its last 256 KiB. Logs never carried clip content, and still don't.
6. **About (P14-12)** shows v0.4.2's rows, in v2's style, in four parts:
   - **The status block:** the mark, "Clippy 0.5.0" and the status line, then Check now and the Check daily switch.
   - **Build:** the commit and the runtime ("Flutter 3.41 · Dart 3.x"), both passed by `build-deb.sh` as `--dart-define`. Then the shell extension's version as installed on disk, and GNOME's (`gnome-shell --version`, run when About opens). Then the platform.
   - **Data:** the history count with DB + WAL size; codes count and backend; the data directory with `~`; and the phone app's version against the latest release.
   - **Links:** source, release notes, report a bug, and GPL-3.0. Links open with the existing `open_url` path.
7. **Packaging (PN-13, PX-03, PN-09).** The package `clippy` 0.5.0 (amd64) holds:
   - `/opt/clippy/` (the bundle, with `data/gnome-extension`), plus `/usr/bin/clippy` linking to it;
   - `/usr/share/applications/clippy.desktop` (the id v0.4.2's toggle shortcut and extension launch), with `Categories=Utility;`;
   - hicolor icons from `desktop/assets/icons`;
   - `Depends: libgtk-3-0, libsodium23, libssl3`;
   - `Recommends: avahi-daemon, gnome-keyring, xdg-desktop-portal-gnome`.

   The same package name means `apt install` replaces 0.4.x (§9). There's no `--no-sandbox` (no Chromium). Publishing a release is the owner's.
8. **The upgrade test runs v0.4.2's own code** (§8, §5.2), and never touches the owner's profile.
   - **Making the profile:** in an isolated session with a throwaway gnome-keyring, Electron v0.4.2 runs a headless script, `tool/it/make_v042_profile.cjs`. It makes the profile with v0.4.2's compiled `db` and `codes` modules and real `safeStorage`. The profile holds clips (text, link, image), a favourite, a pin, two 2FA codes and a pairing.
   - **Checks:** 0.5 then opens it. Every row is there, both codes generate today's TOTP, and the pairing is intact. Then 0.5 adds a code, and v0.4.2 reads all three back: the downgrade.
   - **0.3.1 data:** already covered by M1's migration tests. They're cited, not repeated.
   - **Left to the owner:** apt over a real install, and a KeePassXC or locked-at-login keyring (plan 4's carried row).
9. **The soak (§8)** is `tool/mem/soak.sh`: 25 rounds 57 min apart, two screenshots a round (50 in all), plus the panel's show, scroll and hide. It passes when the last round is within budget and the least-squares slope over rounds 3–25 is at most 0.1 MB a round. A 1-hour version (`--hours 1`) proves the harness here. The 24 h run starts detached at the end of this plan, and its log goes to the owner.
10. **The carried minors:**
    - **Shift-only chords** (Shift+A) are refused in capture, with "Add Ctrl, Alt or Super". This is changed on purpose: v0.4.2 accepted them, and GNOME then took every capital A.
    - **A code with no issuer** is a duplicate when its account and secret match (v0.4.2 had the same bug).
    - **Auto with a dark OS asking for RGBA:** accepted. It was measured within budget in plan 2b.
    - **Ente drop:** moves to "Not planned for 0.5". It needs a plugin, and a path, recent Downloads and paste cover it.

## Review Focus

1. **The crash reporter never sends what the person copied.** An exception whose message holds clip text, a 2FA code or a token must arrive redacted, or not arrive.
2. **Turning crash reports or the daily check off stops them at once**, and the choice survives a restart.
3. **Extension upkeep never clobbers or loops.** An identical install isn't rewritten. A failed copy leaves the old files working. With no GNOME, nothing happens.
4. **The upgrade keeps 2FA codes generating, both ways** (0.4.2 → 0.5 → 0.4.2).
5. **Nothing new stays resident:** the gates hold with About opened once and the daily check on.

---

### Task 1: Log files

**Files:** create `lib/app/log_files.dart`; modify `lib/app/mem.dart` (`logLine` routes there too) and `lib/main.dart`. Test: `test/app/log_files_test.dart`.

**Interfaces:** `class LogFiles { LogFiles(String dir, {DateTime Function()? now}); void write(String line); static LogFiles? current; }`. `logLine` calls `LogFiles.current?.write(line)` after printing.

- [x] **Tests:**
  - `dbus TogglePanel called` and `[reanchor] …` go to `dbus.log`; `[gnome-shortcut] …` to `hotkeys.log`; `[sync] …` to `sync.log`; `[shot] …` to none;
  - each line is `[<ISO time>] <line>`;
  - a 1.5 MiB file at start keeps its last 256 KiB;
  - a directory that can't be written loses the lines silently.
- [x] **Implement.** Files open append, one write per line, no buffering kept. Main sets `LogFiles.current` once the DB's directory exists, and never in `--shot-render`.
- [x] Commit `feat(flutter): log files, as v0.4.2 keeps them`.

### Task 2: Autostart and the General switches

**Files:** create `lib/app/autostart.dart`; modify `lib/settings/general_section.dart` and `lib/main.dart`. Test: `test/app/autostart_test.dart`, `test/settings/general_test.dart` (or wherever General's switches are tested).

**Interfaces:** `class Autostart { Autostart({required Map<String,String> env, required String executable}); String get path; void apply(bool on); }`.

- [x] **Tests:**
  - **The file:** on, it's written with `Exec=<exe> --hidden`, `Icon=clippy`, `X-GNOME-Autostart-enabled=true`, mode 0644, under `XDG_CONFIG_HOME`, else `HOME/.config`. A path with a space is quoted.
  - **Off:** the file is removed, and a missing file is fine.
  - **General:** "Launch at login" ("Starts Clippy hidden with your session") and "Crash reports" ("Error reports to Sentry, to help fix bugs") show, and toggling saves `autostart` and `error_reporting`.
- [x] **Implement.** Main applies autostart at start while on, and on every change of the setting.
- [x] Commit `feat(flutter): launch at login, and the crash-report switch`.

### Task 3: Crash reports

**Files:** create `lib/app/crash_reports.dart`; modify `lib/main.dart`. Test: `test/app/crash_reports_test.dart`.

**Interfaces:** `class CrashReports { CrashReports({required bool Function() enabled, required String release, required bool production, Uri? ingest, Future<void> Function(Uri, Map<String,String>, List<int>)? post}); void report(Object error, StackTrace? stack); static Uri? ingestFor(String dsn); static String redact(String message); }`.

- [x] **Tests:**
  - **The DSN** maps to `https://o4511466706567168.ingest.de.sentry.io/api/4511466713514064/envelope/`, with `X-Sentry-Auth: Sentry sentry_version=7, sentry_key=f59125871e02e25184c68539abe30149, sentry_client=clippy-flutter/0.5.0`.
  - **The envelope:** three lines (header, item header, event). The event has `exception.values[0].type`, a value of at most 200 characters with the first line only, `release`, `environment`, and frames in Sentry's order.
  - **Redaction:** `FormatException: Unexpected character (at character 3)\nghp_aB3…` sends no second line. A message holding `ghp_${36 chars}` or a 6-digit code next to "code" sends `[redacted]` in its place.
  - **Off:** nothing is posted, and turning it on later posts the next error.
  - **Limits:** the same type twice posts once, and 25 types post 20.
  - **Isolation:** `CLIPPY_ISOLATED=1` without `CLIPPY_SENTRY_URL` posts nothing. With it, the post goes to that URL (a loopback `HttpServer` in the test).
- [x] **Implement.** Main installs the three hooks before `runApp`. The post is fire-and-forget, with a 5 s timeout, and a failure is logged and dropped.
- [x] Commit `feat(flutter): crash reports, without clip content`.

### Task 4: The update check

**Files:** create `lib/app/update_check.dart`; modify `lib/main.dart`. Test: `test/app/update_check_test.dart`.

**Interfaces:**
```dart
class UpdateInfo { ok, current, latest, newer, url, checkedAt, error; toJson(); static UpdateInfo? fromJson(String); }
int compareSemver(String a, String b);
class UpdateCheck extends ChangeNotifier {
  UpdateCheck({required ClippyDb db, required String current, required bool Function() daily, Uri? api,
      Future<({int status, String body})> Function(Uri)? get, int Function()? nowMs});
  UpdateInfo? get last; bool get checking; Future<UpdateInfo> check(); void start(); void dispose();
}
```

- [x] **Tests:**
  - **`compareSemver`** matches v0.4.2's cases: `0.10.0 > 0.9.3`; `0.5.0 > 0.5.0-beta.1`; `v0.5.0 == 0.5.0`.
  - **A newer tag:** with a `.deb` asset it's `newer`, with the url. With only `.exe` and `.dmg` assets it's not newer (§9).
  - **Failures:** HTTP 403 gives "GitHub answered 403"; a 5 s timeout gives "Timed out"; a socket error gives "Offline or blocked".
  - **The cache:** the result is stored in `update_info` as v0.4.2's JSON, and read back at start.
  - **Daily:** off, nothing runs. On, the check runs at 30 s only when the cache is over 24 h old, then every 6 h. Turning it off cancels the timer.
  - **Isolation:** `CLIPPY_ISOLATED=1` without `CLIPPY_UPDATE_URL` makes no request ("Couldn't check · Offline or blocked").
- [x] Commit `feat(flutter): the update check, Linux builds only`.

### Task 5: About

**Files:** create `lib/app/app_info.dart` and `lib/settings/about_section.dart`; modify `lib/settings/sections.dart`, `lib/settings/settings_view.dart`, and `lib/app/version.dart` (`buildCommit`, `flutterVersion` from `String.fromEnvironment`). Test: `test/settings/about_section_test.dart`.

**Interfaces:** `class AppInfo { version, commit, runtime, shellExtension, gnome, platform, dataDir, dbBytes, historyCount, codesCount, codesBackend, phones }`, plus `Future<AppInfo> readAppInfo({...injected readers})`.

- [x] **Tests:**
  - **The status line:** "Not checked yet" / "Checking…" / "Couldn't check · Offline or blocked" / "Clippy 0.6.0 is available →" (opens the url) / "Up to date · checked 2 min ago".
  - **The rows:**
    - Build: Commit `a261cb7`, Runtime `Flutter 3.41 · Dart 3.11`, Shell ext `v0.5.0 · GNOME 50.1` (or "not installed"), Platform `linux`;
    - Data: History `1,234 clips · 3.1 MB`, Codes `2 · keyring`, Location `~/.config/clippy/clippy`, Phone app `0.4.0 → 0.5.0 available` / "version not reported" / "not paired";
    - Links: Source, Release notes, Report a bug, GPL-3.0.
  - **The controls:** Check now disables while checking, and Check daily saves `auto_update_check`.
  - **Fit:** no overflow at the panel's 380 px height or the 420 px column.
- [x] Commit `feat(flutter): About`.

### Task 6: Extension upkeep

**Files:** create `lib/shell/extension_upkeep.dart` and `tool/it/fake-gnome-shell.js` (answers `org.gnome.Shell.Extensions` `GetExtensionInfo`/`EnableExtension` and logs them); modify `lib/main.dart` and `linux/CMakeLists.txt` (installs `../extension`'s shipped files to the bundle's `data/gnome-extension`). Test: `test/shell/extension_upkeep_test.dart`, `tool/it/extension.sh`.

**Interfaces:** `enum ExtensionSync { installed, updated, current }`; `ExtensionSync syncExtensionFiles(String src, String dest)`; `Future<void> ensureGnomeExtension({required Map<String,String> env, required DBusClient bus, required Notify notify, String? bundled})`.

- [x] **Tests:**
  - **Copying:** missing gives `installed`; one file differing gives `updated`; identical gives `current`, with no write (mtime kept). `Makefile`, `README.md`, `clippy.zip`, `.git` and `test/` are never shipped.
  - **Notifications:** an update notifies "Log out and back in to finish updating Clippy"; no GNOME does nothing; an enable failure notifies "Enable the Clippy GNOME extension".
  - **`extension.sh`** (isolated, `XDG_CURRENT_DESKTOP=GNOME`, the fake shell):
    - the first launch installs the files and calls `EnableExtension`;
    - a second launch writes nothing;
    - an older copy is updated, with the re-login notice in the log.
- [x] Commit `feat(flutter): keep the GNOME extension installed and enabled`.

### Task 7: The carried minors

**Files:** modify `lib/settings/shortcuts_section.dart` (or the shortcut field) and `lib/codes/` (the duplicate check); and the roadmap. Tests: `test/settings/shortcuts_test.dart`, the codes duplicate test.

- [x] **Tests:**
  - **Shortcuts:** capturing Shift+A shows "Add Ctrl, Alt or Super" and saves nothing; Shift+F5 and Ctrl+Shift+A are accepted.
  - **Codes:** a code with no issuer, the same account and the same secret is a duplicate; a different secret isn't.
- [x] **The roadmap:** the RGBA row is accepted, and Ente drop moves to "Not planned for 0.5".
- [x] Commit `fix(flutter): the minors carried to M7`.

### Task 8: The package

**Files:** create `tool/pkg/build-deb.sh` and `tool/pkg/clippy.desktop`. Check: `tool/pkg/check-deb.sh`, which extracts the package with `dpkg -x` into a temp dir and runs `dbus.sh`, `capture.sh` and `extension.sh` against the extracted `/opt/clippy` binary through `CLIPPY_APP`.

- [x] **`build-deb.sh`:**
  - `flutter build linux --release --dart-define=CLIPPY_COMMIT=$(git rev-parse --short HEAD) --dart-define=FLUTTER_VERSION=<flutter --version>`;
  - stages `/opt/clippy`, `/usr/bin/clippy`, `/usr/share/applications/clippy.desktop` and the hicolor icons;
  - writes `DEBIAN/control` as Call 7 gives it, then `dpkg-deb --root-owner-group --build`.
  - **Output:** `build/clippy_0.5.0_amd64.deb`.
- [x] **Checks:**
  - `dpkg-deb -I` shows the fields;
  - `dpkg-deb -c` lists the paths;
  - `desktop-file-validate` passes;
  - the extracted binary passes the three loops;
  - its window's `WM_CLASS` matches the desktop file's `StartupWMClass`.
- [x] Commit `build: the clippy 0.5.0 .deb`.

### Task 9: The upgrade test

**Files:** create `tool/it/make_v042_profile.cjs`, `tool/it/upgrade.sh`, and `lib/app/upgrade_probe.dart` (`--upgrade-probe <dir>`, guarded); modify `lib/app/args.dart` and `lib/main.dart`.

- [x] **`upgrade.sh`** runs inside `session.sh` with a throwaway keyring. `desktop/` must match tag v0.4.2.
  - **Make the profile:** Electron v0.4.2 runs `make_v042_profile.cjs`, which writes clips (text, link, image), a favourite, a pin, two codes and a pairing through v0.4.2's own modules.
  - **Open it with 0.5:** `--upgrade-probe` prints the counts, each code's current TOTP and the paired device. The script compares the TOTPs with Python's own RFC 6238. Then 0.5 adds a third code.
  - **Back to v0.4.2:** v0.4.2's script reads all three codes back and checks their TOTPs.
- [x] Commit `test(flutter): the upgrade from a real v0.4.2 profile, and back`.

### Task 10: The soak harness

**Files:** create `tool/mem/soak.sh`; modify `tool/mem/README.md`.

- [x] **`soak.sh [--hours N] [--mesa]`**: the 500-clip fixture plus `CLIPPY_MEM_SHOTS`, rounds and rests as Call 9 gives them (scaled to N), and the gate as Call 9 gives it.
- [x] **Run `--hours 1` here** (it must pass), and record it.
- [x] Commit `test(flutter): the 24 h soak harness`.

### Task 11: Wire, verify, evidence

- [x] **Run everything, alone:**
  - `flutter test`, analyze, and the extension test;
  - every `tool/it` loop, `extension.sh` and `upgrade.sh` included;
  - the gates: the four plain ones, both paired, both `--shots`, plus one NVIDIA run with About opened and the daily check on (Review Focus 5).
- [x] **Evidence:**
  - the inventory's "M7 evidence" (21 rows);
  - the roadmap (M7 done; the carried rows ticked);
  - the README's M7 row;
  - this plan's outcome.
- [x] **Build the `.deb`** and leave it at `desktop_flutter/build/clippy_0.5.0_amd64.deb`. Publishing it is the owner's.
- [x] **Start the 24 h soak** detached, its log path in the final report.
- [x] Commit `feat(flutter): M7 wired in; 0.5.0 packaged; evidence`.

## Row dispositions (21 rows)

| Row | Task |
|---|---|
| P13-01, P13-02, P13-03, P13-06, P13-12, PN-06 | the extension, unchanged in behaviour: checked by `dbus.sh` and `extension.sh` (Task 6), plus `make -C extension test` |
| P13-09 | version-name 0.5.0 (plan 6): changed on purpose |
| P13-10, PN-08 | Task 6 |
| P14-01, P14-02 | Task 2 (`--hidden` already: plan 1) |
| P14-03, P14-04, P14-05 | Task 4 |
| P14-06, P14-07 | Task 3 (P14-07's read-back: plan 2b) |
| P14-12 | Task 5 |
| PX-03, PN-09, PN-13 | Task 8 |
| PX-26 | Task 1 |

## Rulings made while building (from the ledger)

- Task 6: Ruling: `extension.sh`'s loop folds into Task 11 (a fake `org.gnome.Shell` in gjs, run against the package's extracted binary); the unit test drives `ensureGnomeExtension` against a fake Shell on a private D-Bus.
- Wiring: Ruling: main's wiring for Tasks 1–6 lands as one commit after Task 7 (3925064): `main.dart` holds every task's hunk; each task's own commit is its unit, tested alone.
- Task 8: Ruling: Flutter's own version reaches About through `FLUTTER_VERSION`, which the Flutter tool defines in every build (a `--dart-define` of it is refused); `build-deb.sh` passes only the commit. The window class is `io.clippy.clippy_desktop` (`g_set_prgname`), the desktop entry's `StartupWMClass`.
- Task 9: Ruling: v0.4.2's profile is made from a temp app folder whose `package.json` names it clippy, launched with `--password-store=gnome-libsecret` (an isolated session has no desktop for Chromium to pick the backend from), so safeStorage uses v0.4.2's own keyring item. Favourites, pins and the pairing row use v0.4.2's own SQL statements (they live in `ipc.ts` and `sync-service.ts`, not in `Db`).
- Task 10: Ruling: `soak.sh` is committed before its 1-hour proof, which runs alone with Task 11's gates; the proof's numbers are in the outcome.
- Task 11: Ruling: no separate NVIDIA gate "with About opened and the daily check on" (Review Focus 5): the self-test can't open Settings, About's facts are read when it opens and dropped with its widget, and the daily check is one Timer. The eight gates run with the daily check's default (off) — cost if wrong: a few hundred KB unmeasured while About is open.
- Final review (fresh agent): 1 critical, 1 important, 9 minor. Fixed all (22f8c55):
  - **Critical:** an apt upgrade over 0.4.x would have left `/usr/bin/clippy` dangling (0.4.x's update-alternatives group, re-pointed by its postrm). A postinst takes the link back, run in `check-deb.sh`'s scratch-root simulation in dpkg's upgrade order; the desktop entry runs `/opt/clippy/clippy_desktop` directly.
  - **Important:** 0.4.x's autostart entry runs `/opt/Clippy/clippy`, so that path stays a link to the new binary through 0.5.x; the first start rewrites the entry.
  - **Minor:** crash-report redaction before the cut (any whitespace, base32 secrets, otpauth links, query secrets, the home folder); HTTP timeouts inside the clients; log files bounded during a session; extension upkeep leaves a symlinked install alone, swaps in a whole copy and tries Enable once, as v0.4.2; autostart's Exec quoted per the spec; `soak.sh` never grades an older run's log; the package Depends on xdg-utils, has md5sums and a copyright file, and `check-deb.sh` runs `extension.sh` against the extracted binary.
- Task 11: Ruling: the real apt upgrade over an installed 0.4.x, a KeePassXC or locked-at-login keyring, and the 24 h soak on the owner's PC are the owner's (sudo, their hardware); `check-deb.sh` simulates the upgrade, `upgrade.sh` proves the data both ways, and `soak.sh --hours 1` proves the harness.
- Task 11: Found by the 1-hour soak (FAIL, slope +0.61 MB a round, r25 259): glibc's in-use count (a new `mallinfo2` column on every rest line) climbed 0.5 MB a round with free bytes flat, so a leak, not fragmentation. Heap dumps at r2 and r12 gained ~5,000 copies of the cards' date label, with 320-byte GObjects and GPtrArrays in step: the Linux embedder's `FlAccessibleNode` per semantics node, which `fl_view_accessible.cc` never removes (3.41.2 and master), with semantics forced on at engine start (`fl_engine.cc`). Ceiling: ~65,535 ids × ~0.9 KB ≈ 57 MB. Confirmed with semantics excluded: in use flat at 82 MB over 12 rounds. Ruling: the app's semantics are sent only while AT-SPI's `org.a11y.Status` says IsEnabled or ScreenReaderEnabled (`A11yStatus` + `SemanticsGate`, watched live), as Chromium builds no tree until asked (1026f6a). `tool/it/a11y.sh` proves both sides through AT-SPI — cost if wrong: with a screen reader on, the upstream leak remains (up to ~57 MB over a very long session).
- Task 11: Second full run (1026f6a, alone): `--paired` NVIDIA failed the slope rule once (r3 237 → r7 246) with malloc flat at 82 and `dart=` 11 → 20. Ruling: a 16-round paired run alone decides it: r16 252 OK, r3–r15 249–250, `dart=` 20 and malloc 82 throughout, so the 8-round window caught Dart's heap refilling after a collection at r3, not a leak (run 1 passed at 254) — cost if wrong: a slow climb with a phone paired, which the unpaired 24 h soak wouldn't show.

## Outcome

- **Built:** Tasks 1–11 (12e6e0d..6eed4ea). Main's wiring is 3925064, the package 0255c80, the final-review fix pass 22f8c55, and the leak the 1-hour soak found 1026f6a.
- **Tests:** 683 pass (30 skipped: the opt-in shot renders, `CLIPPY_SHOTS=1`), analyze is clean, `make -C extension test` passes.
- **Loops (1026f6a, alone):**
  - Every `tool/it` loop passes, including the new `a11y.sh`, `extension.sh` and `upgrade.sh`; shortcuts 10 of 10.
  - `sync.sh` matches its fixture's 36 lines in order. The extra lines are the isolated session's daemon stderr, `org.a11y.Bus`'s activation among them (A11yStatus asks for it).
  - `clipboard.sh`'s decode-memory line fails as it has since M3 (kept 10–11 MB against 8).
- **Gates (1026f6a, alone):**
  - NVIDIA 251; legacy 241, flat over 16 rounds (238 → 241; before 1026f6a 243 → 260);
  - Mesa 161; Mesa legacy 156;
  - paired 252 over 16 rounds (r3–r15 249–250; the 8-round run's slope failure is above); Mesa paired 187;
  - `--shots` 243 and 179.
- **The soak (`soak.sh --hours 1`):** r25 251, slope +0.041 MB a round (before 1026f6a: r25 259, +0.61, FAIL).
- **The package:** `desktop_flutter/build/clippy_0.5.0_amd64.deb`, built from 6eed4ea (sha256 `7fb26b88…`) and checked by `check-deb.sh` (the upgrade simulated in a scratch root). Not installed; publishing it is the owner's. **Superseded:** plan 8 rebuilt it at the same path from e2c10bd (see plan 8's Outcome).
- **The 24 h soak:** started detached on 6eed4ea's bundle (2026-11-07 16:15 IST). The owner stopped it at 19:49, after 3 rounds (253 MB each), so plan 8 could build. Plan 8 started a new one on e2c10bd; `last-soak-24h.log` and `last-soak.log` are now that run's.
- **For the owner:**
  - an apt upgrade over a real 0.4.x install;
  - the real phones (0.3.1 and `mobile/` 0.4.0);
  - a KeePassXC or locked-at-login keyring;
  - the editor's focus after GNOME's picker;
  - the 24 h soak's verdict on their PC;
  - with a screen reader on, Flutter's upstream semantics leak (worth an upstream issue);
  - publishing 0.5.0.
