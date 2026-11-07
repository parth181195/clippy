import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../app/mem.dart' show logLine;
import '../capture/clipboard_channel.dart';
import '../capture/pipeline.dart';
import '../capture/watcher.dart';
import '../panel/panel_model.dart';
import '../panel/panel_window.dart';
import '../shell/copy_feedback.dart' show Notify;
import 'editor_model.dart';
import 'editor_view.dart';
import 'png_info.dart';
import 'save_path.dart';
import 'shot_channel.dart';
import 'shot_source.dart';

/// One open editor: its marks, the preview it shows, and the shot.
class EditorSession {
  EditorSession({required this.model, required this.preview, required this.hasOriginal, required this.png, this.original});
  final EditorModel model;
  final ui.Image preview;
  final bool hasOriginal;
  final Uint8List png;

  /// GNOME's saved file, where Ctrl S saves next to.
  final String? original;
}

/// Take a screenshot (spec §7, plan 6 Calls 1–6): hide, capture with the
/// image hold on, open the editor; then copy, save or close. One capture
/// makes at most one clip (Call 2), none while incognito.
class ScreenshotFlow {
  ScreenshotFlow({
    required this.source,
    required this.watcher,
    required this.shots,
    required this.clipboard,
    required this.pipeline,
    required this.window,
    required this.model,
    required this.incognito,
    required this.notify,
    this.settle = const Duration(milliseconds: 250),
    this.copiedFor = const Duration(seconds: 2),
    DateTime Function()? now,
    Map<String, String>? env,
    this.devicePixelRatio = 1,
  })  : _now = now ?? DateTime.now,
        _env = env ?? Platform.environment;

  final Future<ShotSource> Function() source;
  final ClipboardWatcher watcher;
  final ShotChannel shots;
  final ClipboardChannel clipboard;
  final CapturePipeline pipeline;
  final EditorWindow window;
  final PanelModel model;
  final bool Function() incognito;
  final Notify notify;
  final Duration settle, copiedFor;
  final double devicePixelRatio;
  final DateTime Function() _now;
  final Map<String, String> _env;

  bool _busy = false;
  bool get busy => _busy;
  final _session = ValueNotifier<EditorSession?>(null);
  ValueListenable<EditorSession?> get session => _session;
  bool get editing => _session.value != null;

  ImageHold? _hold;
  ({Uint8List png, Uint8List thumb, int width, int height, String? sha256})? _copied;
  String? _savedTo;
  Timer? _copiedTimer;

  Future<void> focusEditor() => window.focusEditor();

  void _report(String message, {required bool fromPanel}) {
    if (fromPanel) {
      model.showToast(message, tone: ToastTone.warn);
    } else {
      unawaited(notify('Screenshot', message));
    }
  }

  /// The top-bar item, Ctrl K, the chord or D-Bus TakeScreenshot.
  Future<void> take({bool fromPanel = false}) async {
    if (editing) return focusEditor(); // nothing drops the marks
    if (_busy) return;
    _busy = true;
    final panelWasOpen = window.mode.value == WindowMode.panel;
    ImageHold? hold;
    try {
      await window.hide();
      await Future<void>.delayed(settle); // the panel and the menu's fade stay out of the shot
      final src = await source();
      hold = src.leavesClipboardCopy ? watcher.holdImages() : null;
      final r = await src.capture();
      switch (r) {
        case ShotCancelled():
          hold?.end();
          if (fromPanel) await window.show();
          return;
        case ShotFailed(:final reason):
          hold?.end();
          _report(reason, fromPanel: fromPanel || panelWasOpen);
          if (panelWasOpen) await window.show();
          return;
        case ShotTaken(:final path, :final temporary):
          final Uint8List png;
          try {
            png = File(path).readAsBytesSync();
            if (temporary) File(path).deleteSync();
          } on FileSystemException {
            hold?.end();
            _report('Couldn’t open the screenshot', fromPanel: fromPanel || panelWasOpen);
            return;
          }
          final size = pngSize(png);
          hold?.end(shot: size);
          if (size == null) {
            _report('Couldn’t open the screenshot', fromPanel: fromPanel || panelWasOpen);
            return;
          }
          final shot = ui.Size(size.$1.toDouble(), size.$2.toDouble());
          final layout = await window.layoutEditor(shot);
          final ShotPreview preview;
          try {
            preview = await shots.preview(png,
                maxWidth: (layout.canvas.width * devicePixelRatio).ceil(),
                maxHeight: (layout.canvas.height * devicePixelRatio).ceil());
          } on ShotError catch (e) {
            _report(e.message, fromPanel: fromPanel || panelWasOpen);
            return;
          }
          final shown = pngSize(preview.png);
          logLine('[shot] preview ${shown?.$1}x${shown?.$2} for a ${layout.canvas.width.round()}x'
              '${layout.canvas.height.round()} canvas at ${devicePixelRatio}x');
          final codec = await ui.instantiateImageCodec(preview.png);
          final image = (await codec.getNextFrame()).image;
          codec.dispose();
          _hold = hold;
          _copied = null;
          _savedTo = null;
          _session.value = EditorSession(
              model: EditorModel(shot: shot, scale: layout.scale),
              preview: image,
              hasOriginal: !temporary,
              png: png,
              original: temporary ? null : path);
          await window.showEditor(layout.window);
      }
    } catch (e) {
      hold?.end();
      logLine('[shot] failed: ${e.runtimeType}');
      _report('Couldn’t open the screenshot', fromPanel: fromPanel || panelWasOpen);
    } finally {
      _busy = false;
    }
  }

  /// The marks on the full-size shot; with none, the original bytes as they
  /// are (no render).
  Future<({Uint8List png, Uint8List thumb, int width, int height, String? sha256})> _result(EditorSession s) async {
    final strokes = s.model.finished;
    if (strokes.isEmpty) {
      final thumb = await clipboard.thumbnail(s.png) ?? Uint8List(0);
      return (png: s.png, thumb: thumb, width: s.model.shot.width.round(), height: s.model.shot.height.round(), sha256: null);
    }
    final r = await shots.render(s.png, strokes);
    return (png: r.png, thumb: r.thumb, width: r.width, height: r.height, sha256: r.sha256);
  }

  EditorActions get actions => EditorActions(copy: _copy, save: _save, close: _close);

  Future<void> _copy({required bool close}) async {
    final s = _session.value;
    if (s == null) return;
    final m = s.model;
    m.setStatus(const EditorStatus(EditorStatusKind.busy));
    try {
      final r = await _result(s);
      await clipboard.writeImage(r.png); // Clippy's own write: never captured
      _copied = r;
    } on ShotError catch (e) {
      m.setStatus(EditorStatus(EditorStatusKind.error, e.message));
      return;
    }
    if (close) return _finish();
    m.markTaken(const EditorStatus(EditorStatusKind.copied, 'Copied'));
    _copiedTimer?.cancel();
    _copiedTimer = Timer(copiedFor, () {
      if (m.status.kind == EditorStatusKind.copied) m.setStatus(const EditorStatus(EditorStatusKind.idle));
    });
  }

  Future<void> _save() async {
    final s = _session.value;
    if (s == null) return;
    final m = s.model;
    // A later save in the session overwrites the first save's file.
    final path = _savedTo ??
        annotatedPath(original: s.original, pictures: picturesDir(_env), now: _now(), exists: (f) => File(f).existsSync());
    try {
      final r = await _result(s);
      Directory(p.dirname(path)).createSync(recursive: true);
      final part = File('$path.part');
      part.writeAsBytesSync(r.png, flush: true);
      part.renameSync(path);
      _savedTo = path;
      m.markTaken(EditorStatus(EditorStatusKind.saved, 'Saved to ${p.basename(path)}'));
    } on FileSystemException catch (e) {
      try {
        File('$path.part').deleteSync();
      } on FileSystemException {
        // nothing was written
      }
      m.setStatus(EditorStatus(EditorStatusKind.error, 'Couldn’t save: ${e.osError?.message ?? e.message}'));
    } on ShotError catch (e) {
      m.setStatus(EditorStatus(EditorStatusKind.error, e.message));
    }
  }

  Future<void> _close() => _finish();

  /// History records what the capture leaves on the clipboard (Call 2):
  /// the last copy; else GNOME's raw shot, if its copy was dropped; never
  /// while incognito.
  Future<void> _finish() async {
    final s = _session.value;
    if (s == null) return;
    _copiedTimer?.cancel();
    if (!incognito()) {
      final copied = _copied;
      if (copied != null) {
        pipeline.storeOwnImage(
            png: copied.png, thumb: copied.thumb, width: copied.width, height: copied.height, sha256: copied.sha256, sourceApp: 'screenshot');
      } else if (_hold?.droppedShotCopy ?? false) {
        final thumb = await clipboard.thumbnail(s.png) ?? Uint8List(0);
        pipeline.storeOwnImage(
            png: s.png, thumb: thumb, width: s.model.shot.width.round(), height: s.model.shot.height.round(), sourceApp: 'screenshot');
      }
    }
    _hold = null;
    _copied = null;
    _session.value = null; // the editor unmounts and disposes its preview
    await window.closeEditor();
  }
}
