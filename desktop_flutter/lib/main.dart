import 'dart:async';
import 'dart:convert';
import 'dart:io' hide ContentType;
import 'dart:ui' show PlatformDispatcher;

import 'package:dbus/dbus.dart';
import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';

import 'actions/open_clip.dart';
import 'actions/dash_guard.dart';
import 'actions/run_action.dart';
import 'app/args.dart';
import 'app/version.dart';
import 'app/incognito.dart';
import 'app/clipboard_probe.dart';
import 'app/app_info.dart';
import 'app/autostart.dart';
import 'app/crash_reports.dart';
import 'app/log_files.dart';
import 'app/update_check.dart';
import 'app/upgrade_probe.dart';
import 'app/mem.dart';
import 'app/state.dart';
import 'capture/clipboard_channel.dart';
import 'capture/pipeline.dart';
import 'capture/thumbnail_backfill.dart';
import 'capture/watcher.dart';
import 'data/clip.dart';
import 'data/clippy_db.dart';
import 'data/settings_store.dart';
import 'settings/shortcuts_section.dart' show shortcutChords;
import 'links/previews.dart';
import 'codes/codes_controller.dart';
import 'codes/codes_probe.dart';
import 'codes/codes_service.dart';
import 'codes/safe_storage.dart';
import 'panel/clip_meta.dart' show appMark;
import 'panel/empty_state.dart' show chordText;
import 'panel/sync_caption.dart';
import 'sync/clipboard_sync.dart' show themePayload;
import 'sync/sync_probe.dart';
import 'sync/sync_service.dart';
import 'sync/transfers.dart';
import 'shell/colour_picker.dart';
import 'shot/editor_view.dart';
import 'shot/portal_shots.dart';
import 'shot/screenshot_flow.dart';
import 'shot/shot_channel.dart';
import 'shot/shot_probe.dart';
import 'shot/shot_render_probe.dart';
import 'shell/copy_feedback.dart';
import 'shell/extension_upkeep.dart';
import 'shell/gnome_shortcuts.dart';
import 'shell/window_visual.dart';
import 'panel/geometry.dart';
import 'panel/mem_selftest.dart';
import 'panel/panel_window.dart';
import 'panel/screen_channel.dart';
import 'panel/panel_model.dart';
import 'panel/panel_view.dart';
import 'paste/paste_service.dart';
import 'shell/a11y_status.dart';
import 'shell/app_service.dart';
import 'shell/focused_app.dart';
import 'shell/shell_client.dart';
import 'ui/tokens.dart';

Future<void> main(List<String> argv) async {
  final args = AppArgs.parse(argv);
  // Test-only flags never run outside the isolated harness (spec §8).
  final refused = testFlagGuard(args, Platform.environment);
  if (refused != null) {
    stderr.writeln('test-only flags run only inside tool/it/session.sh');
    exit(refused);
  }
  WidgetsFlutterBinding.ensureInitialized();

  if (args.shotRender case final dir?) {
    await windowManager.ensureInitialized();
    runApp(const SizedBox.shrink());
    await runShotRender(dir);
    exit(0);
  }
  if (args.clipboardProbe) {
    await windowManager.ensureInitialized();
    runApp(const SizedBox.shrink());
    return runClipboardProbe(ClipboardChannel());
  }

  // 1. Claim the name. A second Clippy hands off to the first and exits
  //    before it touches the database (Review Focus 3).
  final bus = DBusClient.session();
  if (!await claimAppName(bus, hidden: args.hidden)) {
    logLine('another Clippy owns $appBusName${args.hidden ? '' : '; asked it to show its panel'}');
    exit(0);
  }
  // Exported at once: a call that arrives while start-up is still building
  // the panel waits for the handlers instead of failing (plan 1 minor).
  final handlers = Completer<AppHandlers>();
  await bus.registerObject(ClippyAppService(handlers.future));
  // 2. Open the database in place (spec §5.2). The memory self-test only ever
  //    opens its fixture copy, never the real one (Review Focus 5).
  final selftest = args.memSelftest;
  final dbPath = selftest != null ? p.join(selftest, 'clippy.db') : ClippyDb.defaultPath();
  final db = ClippyDb.open(dbPath);
  LogFiles.current = LogFiles(p.dirname(dbPath));
  // Live settings: Settings edits them, and what reads them below sees the change.
  final settings = SettingsStore(db);
  // Crash reports (P14-06, plan 7 Call 1): Dart errors, the switch read live;
  // none from the memory self-test. Errors still print as before.
  final crash = CrashReports(
      enabled: () => selftest == null && settings.value.errorReporting,
      release: 'clippy@$appVersion',
      production: kReleaseMode);
  final presentError = FlutterError.onError;
  FlutterError.onError = (d) {
    presentError?.call(d);
    crash.report(d.exception, d.stack);
  };
  PlatformDispatcher.instance.onError = (e, s) {
    crash.report(e, s);
    return false;
  };
  // Translucency is chosen before the window exists: keep the runner's marker
  // in step (plan 2b Call 10).
  syncTranslucencyMarker(dbPath, settings.value);
  if (args.rgba) logLine('window: RGBA visual');
  // The global shortcuts are GNOME custom keybindings, written at start and
  // on every change (PX-09). The memory self-test leaves them alone.
  final gnome = GnomeShortcuts();
  if (selftest == null) unawaited(gnome.installAll(shortcutChords(settings.value)));
  // The update check (P14-03, P14-04): asked by About, or daily if chosen.
  final updates = UpdateCheck(db: db, current: appVersion, daily: () => selftest == null && settings.value.autoUpdateCheck)
    ..start();
  // The GNOME extension, kept in step with the bundle's (P13-10, PN-08).
  if (selftest == null) unawaited(ensureGnomeExtension(env: Platform.environment, bus: bus, notify: dbusNotify(bus)));
  // Launch at login (P14-01): rewritten at every start while on.
  final autostart = Autostart(env: Platform.environment, executable: Platform.resolvedExecutable);
  if (selftest == null && settings.value.autostart) autostart.apply(true);
  // The panel's state outlives its widget tree, which hides unmount (P03-08).
  final model = PanelModel(
      db: db, screenSharing: screenSharing, linkPreviews: () => settings.value.linkPreviewsEnabled, hasCodes: true)
    ..refresh();
  // Link previews (P08-01–P08-08): each new link once, while the setting is
  // on; a landed preview re-lists the panel in place.
  final previews = LinkPreviews(
      db: db, enabled: () => selftest == null && settings.value.linkPreviewsEnabled, onUpdated: (_) => model.refresh());
  // Sync (M5), made once the clipboard exists; the settings hook needs it.
  late final SyncService sync;
  settings.onApplied = (old, now) {
    if (old.windowTransparent != now.windowTransparent || old.theme != now.theme) {
      syncTranslucencyMarker(dbPath, now);
    }
    // THEME goes again when the resolved theme or accent changes (P11-21 ~).
    final b = WidgetsBinding.instance.platformDispatcher.platformBrightness;
    if (themePayload(old, b) != themePayload(now, b)) sync.pushTheme();
    if (selftest == null && old.autostart != now.autostart) autostart.apply(now.autostart);
    if (old.autoUpdateCheck != now.autoUpdateCheck) updates.start();
    final chords = shortcutChords(now);
    if (selftest == null && chords.entries.any((e) => shortcutChords(old)[e.key] != e.value)) {
      unawaited(gnome.installAll(chords));
    }
    if (old.linkPreviewsEnabled != now.linkPreviewsEnabled) model.refresh();
    // Any save while previews are on backfills the newest links (P08-03).
    if (now.linkPreviewsEnabled) unawaited(previews.backfill());
  };
  // 3. Capture.
  // Incognito (P06-01–P06-04): in memory only, so every launch starts off.
  final incognito = Incognito(autoOff: () => Duration(seconds: settings.value.incognitoAutoDisableSecs));
  final feedback = CopyFeedback(settings: () => settings.value, soundFile: bundledCopySound(), notify: dbusNotify(bus));
  final focused = FocusedApp();
  final clipboard = ClipboardChannel();
  sync = SyncService(
    db: db,
    settings: () => settings.value,
    version: appVersion,
    hostOverride: args.syncHost,
    cutThumbnail: clipboard.thumbnail,
    afterTransfer: () => unawaited(clipboard.trim()),
  )..onRemoteClip = (id, type) {
      // A phone's clip: the panel re-lists, a link gets its preview; it's
      // never pruned here (P02-18).
      model.refresh();
      if (type == ContentType.link) unawaited(previews.ensure(id));
    };
  WidgetsBinding.instance.addObserver(_Brightness(sync.pushTheme));
  final watcher = ClipboardWatcher(
    clipboard,
    isPaused: () => incognito.on,
    skipSensitive: () => settings.value.skipSensitive,
    textPoll: Duration(milliseconds: settings.value.pollingMs),
  );
  final pipeline = CapturePipeline(
    db: db,
    excludedApps: db.excludedApps,
    historySize: () => settings.value.historySize,
    focusedApp: focused.current,
    onNewClip: (id, type) {
      logLine('clip $id ${type.name}');
      // The sound and the notification for a new local capture (P01-18).
      if (selftest == null) unawaited(feedback.captured(type, db.summaryOf(id)?.preview ?? ''));
      model.onNewClip(id);
      // v0.4.2's order: sound, notification, panel, phone, then the preview.
      sync.onLocalClip(id, type);
      if (type == ContentType.link) unawaited(previews.ensure(id));
    },
  );
  watcher.clips.listen(pipeline.handle);
  var wasPaused = false;
  incognito.addListener(() {
    if (wasPaused && !incognito.on) unawaited(watcher.skipCurrent());
    wasPaused = incognito.on;
  });
  // 4. The panel window, paste, and the D-Bus service that drives them.
  await windowManager.ensureInitialized();
  final shell = ShellClient(bus);
  final panel = PanelWindow(
    shell: shell,
    screen: const ScreenChannel(),
    position: () => PanelPosition.parse(settings.value.panelPosition),
    trim: clipboard.trim,
    onHidden: model.onHidden,
  );
  await panel.init();
  final paste = PasteService(
    db: db,
    clipboard: clipboard,
    hidePanel: panel.hideForPaste,
    focusedApp: focused.current,
    pasteChord: shell.pasteChord,
  );
  // The screen colour picker (P07-08–P07-10): the portal's loupe, then a
  // colour clip from "color picker" with the copy sound.
  final picking = PickFlow(
    db: db,
    model: model,
    pick: () => pickColour(bus),
    hide: panel.hide,
    show: panel.show,
    sound: () => unawaited(feedback.picked()),
  );
  // Screenshots (M6): GNOME's picker through the portal, then the editor in
  // the same window.
  // The memory self-test's screenshots come from fixture files (test only).
  final memShots = selftest != null && Platform.environment['CLIPPY_MEM_SHOTS'] != null
      ? MemShots(Platform.environment['CLIPPY_MEM_SHOTS']!)
      : null;
  final shotsFlow = ScreenshotFlow(
    source: () async => memShots?.source ?? PortalShots(bus),
    watcher: watcher,
    shots: ShotChannel(),
    clipboard: clipboard,
    pipeline: pipeline,
    window: panel,
    model: model,
    incognito: () => incognito.on,
    notify: dbusNotify(bus),
    devicePixelRatio: () => WidgetsBinding.instance.platformDispatcher.views.first.devicePixelRatio,
  );
  // The window manager's close (Alt+F4) never quits: the editor takes it as
  // Esc does, the panel hides (M6 review C1).
  panel.onCloseWhileEditing = shotsFlow.requestClose;
  // Two-factor codes (M4): secrets in v0.4.2's keyring-held format, read and
  // generated only in lib/codes/. A missing Secret Service can't stall start.
  final storage = selftest == null
      ? await SafeStorage.open(bus: bus, timeout: const Duration(seconds: 2))
      : SafeStorage.none();
  final codes = CodesService(
      db: db,
      storage: storage,
      settings: () => settings.value,
      // A copied code is skipped by text too, not only as Clippy's own write:
      // a clipboard keeper can take ownership (v0.4.2's ignoreText; final review, M4).
      writeText: (text) {
        watcher.ignoreText(text);
        return clipboard.writeText(text);
      },
      readText: clipboard.readText,
      // Opening Codes with the keyring locked asks again, with its dialog.
      reopen: selftest == null
          ? ({bool interactive = false}) =>
              SafeStorage.open(bus: bus, timeout: const Duration(seconds: 2), interactive: interactive)
          : null);
  final codesView = CodesController(
    codes: codes,
    model: model,
    settings: () => settings.value,
    screenSharing: screenSharing,
    pasteText: (text, mode) {
      watcher.ignoreText(text);
      unawaited(paste.pasteText(text, mode: mode));
    },
    focusedAppName: () => appMark(focused.current())?.name,
  );
  handlers.complete(AppHandlers(
    onToggle: panel.toggle,
    onShow: panel.show,
    onHide: panel.hide,
    // Not while the editor is up: it would rewrite the clipboard under it
    // (plan 6 Call 3; M6 review m2).
    onPasteLast: () => shotsFlow.editing ? null : paste.pasteLast(),
    onToggleIncognito: incognito.toggle,
    onSetFocusedApp: focused.pushFromShell,
    onPickColor: () => unawaited(picking.fromShortcut()),
    onClipboardChanged: watcher.markChanged,
    onScreenSharing: (on) {
      screenSharing.value = on;
      logLine('[screen] sharing $on');
    },
    // The open-codes chord and D-Bus OpenCodes land on Codes (P09-02).
    onTakeScreenshot: () => unawaited(shotsFlow.take()),
    onOpenCodes: () {
      logLine('[codes] open');
      // Straight to the codes, whatever was open (final review, M4).
      model
        ..closeOverlay()
        ..closeSettings()
        ..closeCodesScreen()
        ..closeColour()
        ..setQuery('')
        ..setTab(PanelTab.codes);
      unawaited(panel.show());
    },
    onQuit: () {
      unawaited(sync.stop());
      watcher.dispose();
      db.close();
      exit(0);
    },
  ));
  logLine('ready');
  // No server unless a phone is paired (v0.4.2); the outbox's old rows go.
  await sync.start();
  if (args.syncProbe case final dir?) unawaited(runSyncProbe(dir, sync));
  if (args.codesProbe case final dir?) unawaited(runCodesProbe(dir, codes: codes, view: codesView));
  if (args.shotProbe case final dir?) runShotProbe(dir, shotsFlow);
  if (args.upgradeProbe case final dir?) unawaited(runUpgradeProbe(dir, db: db, codes: codes));
  // 5. The UI. Ctrl+O's copies of images and files are emptied at start.
  final runtimeDir = Platform.environment['XDG_RUNTIME_DIR'];
  if (runtimeDir != null) emptyOpenDir(runtimeDir);
  final actions = runAction();
  final dashGuard = DashGuard();
  final scroll = ScrollController();
  final a11y = await A11yStatus.watch(bus);
  runApp(MaterialApp(
    debugShowCheckedModeBanner: false,
    // The accessibility tree only while assistive technology is on (the
    // Linux embedder never frees a semantics node: see A11yStatus).
    builder: (context, child) => SemanticsGate(active: a11y.active, child: child!),
    theme: clippyTheme(ClippyColors.oled()),
    home: Scaffold(
      body: ValueListenableBuilder<bool>(
        valueListenable: panel.mounted,
        builder: (context, mounted, _) => !mounted
            ? const SizedBox.shrink()
            : ValueListenableBuilder<EditorSession?>(
                valueListenable: shotsFlow.session,
                builder: (context, shot, _) => shot != null
                    ? ShotEditorView(
                        key: ObjectKey(shot),
                        model: shot.model,
                        preview: shot.preview,
                        hasOriginal: shot.hasOriginal,
                        on: shotsFlow.actions)
                    : PanelView(
                model: model,
                db: db,
                controller: scroll,
                settings: settings,
                docked: () => (panel.shownAt ?? PanelPosition.parse(settings.value.panelPosition)).name,
                translucentWindow: args.rgba,
                gnome: gnome,
                incognito: incognito,
                codes: codesView,
                sync: sync,
                panelChord: settings.value.hotkeyPanel,
                pasteLastChord: settings.value.hotkeyPasteLast,
                screenshotChord: settings.value.hotkeyScreenshot,
                updates: updates,
                appInfo: () async => AppInfo(
                    version: appVersion,
                    commit: buildCommit.isEmpty ? null : buildCommit,
                    runtime: runtimeText(),
                    shellExtension: shellExtensionVersion(Platform.environment),
                    gnome: await gnomeVersion(),
                    platform: Platform.operatingSystem,
                    dataDir: tildePath(p.dirname(dbPath), Platform.environment['HOME']),
                    dbBytes: dbBytes(dbPath),
                    historyCount: db.clipCount(),
                    codesCount: db.otpCount(),
                    codesBackend: codes.storage.backend,
                    phones: [for (final d in db.pairedDevices()) (name: d.label, appVersion: d.appVersion)]),
                openUrl: (url) => unawaited(Process.run('xdg-open', [url]).then((_) {}, onError: (_) {})),
                showTips: true,
                on: PanelCallbacks(
                  paste: (id, mode) => unawaited(paste.pasteClip(id, mode: mode)),
                  pasteText: (text, mode) => unawaited(paste.pasteText(text, mode: mode)),
                  copyOnly: (id) => unawaited(paste.copyOnly(id)),
                  copyText: paste.copyText,
                  pickColour: () => unawaited(picking.fromPanel()),
                  takeScreenshot: () => unawaited(shotsFlow.take(fromPanel: true)),
                  screenshotKeys: () => chordText(settings.value.hotkeyScreenshot),
                  open: (id) async {
                    final c = db.summaryOf(id);
                    if (c == null) return;
                    if (c.type == ContentType.link && !isWebLink(db.textOf(id) ?? '')) {
                      model.showToast('Not a web link', tone: ToastTone.warn);
                      return;
                    }
                    if (await openClip(db, c, runtimeDir: runtimeDir)) {
                      unawaited(panel.hide());
                    } else {
                      model.showToast("Couldn't open it", tone: ToastTone.warn);
                    }
                  },
                  runAction: (id, a) async {
                    final c = db.contentFor(id);
                    if (c == null) return const ActionFailed('clip not found');
                    final content = utf8.decode(c.content, allowMalformed: true);
                    if (!dashGuard.allows(id, a.id, content)) return ActionAsk(dashQuestion(a.label));
                    return actions(a, content);
                  },
                  hide: () => unawaited(panel.hide()),
                  settings: model.toggleSettings,
                  incognito: incognito.toggle,
                  pair: model.openPair,
                  send: (id, {deviceId}) => sync.send(id, deviceId: deviceId),
                  phones: () => [
                    for (final p in sync.phones())
                      (deviceId: p.device.deviceId, name: p.device.label, connected: p.connected),
                  ],
                  delivery: sync.deliveryOf,
                  caption: () => captionFor(sync, paused: incognito.on),
                  retrySync: sync.retry,
                  devices: () {
                    settings.update((v) => v.copyWith(uiSettingsSection: 'devices'));
                    model.openSettings();
                  },
                  transferRows: () => [
                    for (final t in sync.transfers.rows)
                      if (t.outbound) (id: t.id, name: t.name, failed: t.status == TransferStatus.failed),
                  ],
                  cancelTransfer: sync.transfers.cancel,
                  retryTransfer: (id) => unawaited(sync.transfers.retry(id)),
                ),
              ),
              ),
      ),
    ),
  ));
  // Upgraded from Electron: re-cut its full-size "thumbnails" in the
  // background once start-up has settled (final review, Important 4).
  Timer(const Duration(seconds: 3), () async {
    final n = await backfillThumbnails(db, clipboard.thumbnail);
    if (n > 0) logLine('re-cut $n legacy thumbnails');
    model.refresh(); // the backfill learnt every thumbnail's size: cards get their widths
  });
  if (selftest != null) return runMemSelftest(panel: panel, scroll: scroll, shots: memShots == null ? null : (memShots, shotsFlow));
  // A cold start without --hidden opens the panel; the main thread is busy
  // then, so the shell gets 1 s to answer (P03-32).
  if (!args.hidden) unawaited(panel.show(shellTimeout: const Duration(seconds: 1)));
}

/// The OS's light or dark changing: a phone gets the new THEME (Auto).
class _Brightness with WidgetsBindingObserver {
  _Brightness(this.changed);
  final VoidCallback changed;

  @override
  void didChangePlatformBrightness() => changed();
}
