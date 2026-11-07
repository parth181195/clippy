import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:clippy_desktop/capture/clipboard_channel.dart';
import 'package:clippy_desktop/capture/pipeline.dart';
import 'package:clippy_desktop/capture/watcher.dart';
import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/panel/panel_model.dart';
import 'package:clippy_desktop/panel/panel_window.dart';
import 'package:clippy_desktop/shot/editor_model.dart';
import 'package:clippy_desktop/shot/screenshot_flow.dart';
import 'package:clippy_desktop/shot/shot_channel.dart';
import 'package:clippy_desktop/shot/shot_source.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../capture/fake_clipboard.dart';

final events = <String>[];

class FakeWindow implements EditorWindow {
  final _mode = ValueNotifier(WindowMode.hidden);
  @override
  ValueListenable<WindowMode> get mode => _mode;
  void open() => _mode.value = WindowMode.panel;
  @override
  Future<void> show() async {
    events.add('show');
    _mode.value = WindowMode.panel;
  }

  @override
  Future<void> hide() async {
    events.add('hide');
    if (_mode.value == WindowMode.panel) _mode.value = WindowMode.hidden;
  }

  @override
  Future<({ui.Rect window, ui.Size canvas, double scale})> layoutEditor(ui.Size shot) async =>
      (window: const ui.Rect.fromLTWH(0, 0, 640, 400), canvas: shot / 2, scale: 0.5);
  @override
  Future<void> showEditor(ui.Rect window) async {
    events.add('editor');
    _mode.value = WindowMode.editor;
  }

  @override
  Future<void> focusEditor() async => events.add('focus');
  @override
  Future<void> closeEditor() async {
    events.add('close');
    _mode.value = WindowMode.hidden;
  }
}

/// GNOME's order: the file, the same shot on the clipboard, then the answer.
class FakeSource implements ShotSource {
  FakeSource(this.result, {this.copy, this.copies = true, this.gate});
  final ShotResult result;
  final void Function()? copy;
  final bool copies;
  final Completer<void>? gate;
  @override
  bool get leavesClipboardCopy => copies;
  @override
  Future<ShotResult> capture() async {
    events.add('capture');
    copy?.call();
    await gate?.future;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    return result;
  }
}

Future<Uint8List> pngOf(int w, int h) async {
  final r = ui.PictureRecorder();
  ui.Canvas(r).drawRect(ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), ui.Paint()..color = const ui.Color(0xFF283C50));
  final img = await r.endRecording().toImage(w, h);
  return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late ClippyDb db;
  late PanelModel model;
  late FakeClipboard fakeClip;
  late ClipboardWatcher watcher;
  late FakeWindow window;
  late Uint8List png;
  late String file;
  final renders = <int>[], written = <Uint8List>[], notes = <String>[];
  var paused = false;
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('clippy-flow-');
    db = ClippyDb.open('${tmp.path}/c.db');
    model = PanelModel(db: db, toastFor: const Duration(seconds: 30));
    fakeClip = FakeClipboard()..targets = ['image/png'];
    watcher = ClipboardWatcher(fakeClip, isPaused: () => false, skipSensitive: () => true, textPoll: const Duration(milliseconds: 10));
    window = FakeWindow();
    events.clear();
    renders.clear();
    written.clear();
    notes.clear();
    paused = false;
    png = await pngOf(64, 40);
    file = '${tmp.path}/Screenshot From 2026-11-07 10-11-12.png';
    File(file).writeAsBytesSync(png);
    messenger.setMockMethodCallHandler(const MethodChannel('clippy/shot'), (call) async {
      final a = call.arguments as Map;
      if (call.method == 'preview') return {'png': await pngOf(32, 20), 'width': 64, 'height': 40};
      renders.add((a['strokes'] as List).length);
      return {'png': Uint8List.fromList([1, 2, 3]), 'thumb': Uint8List.fromList([4]), 'width': 64, 'height': 40, 'sha256': 'rendered'};
    });
    messenger.setMockMethodCallHandler(const MethodChannel('clippy/clipboard'), (call) async {
      if (call.method == 'writeImage') written.add(call.arguments as Uint8List);
      if (call.method == 'thumbnail') return Uint8List.fromList([5]);
      return null;
    });
  });
  tearDown(() {
    watcher.dispose();
    model.dispose();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  ScreenshotFlow flow(ShotSource src) => ScreenshotFlow(
        source: () async => src,
        watcher: watcher,
        shots: ShotChannel(),
        clipboard: ClipboardChannel(),
        pipeline: CapturePipeline(
            db: db, excludedApps: () => const [], historySize: () => 3, focusedApp: () => null, onNewClip: (_, _) {}),
        window: window,
        model: model,
        incognito: () => paused,
        notify: (t, b) async => notes.add(b),
        settle: const Duration(milliseconds: 10),
        env: {'HOME': tmp.path},
      );

  List<ClipSummary> shots() => db.listClips().where((c) => c.sourceApp == 'screenshot').toList();

  void gnomeCopy() {
    fakeClip.image = ImageRead(png: Uint8List.fromList([9]), thumb: Uint8List(1), width: 64, height: 40, sha256: 'gnome');
    fakeClip.emitChange();
  }

  test('the order: hide, capture, then the editor; Enter makes one clip, the render', () async {
    final f = flow(FakeSource(ShotTaken(file), copy: gnomeCopy));
    await f.take();
    expect(events, ['hide', 'capture', 'editor']);
    f.session.value!.model
      ..begin(const ui.Offset(1, 1))
      ..extend(const ui.Offset(9, 9))
      ..end();
    await f.actions.copy(close: true);
    expect(renders, [1]);
    expect(written.single, [1, 2, 3]);
    expect(events.last, 'close');
    expect(shots().single.byteSize, 3);
    expect(db.listClips().where((c) => c.sourceApp != 'screenshot'), isEmpty); // GNOME's copy never became a clip
  });

  test("Esc keeps GNOME's raw shot only when its copy was dropped; none without a copy or on a cancel", () async {
    var f = flow(FakeSource(ShotTaken(file), copy: gnomeCopy));
    await f.take();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await f.actions.close();
    expect(shots().single.byteSize, png.length);
    db.deleteClip(shots().single.id, force: true);
    f = flow(FakeSource(ShotTaken(file))); // no copy
    await f.take();
    await f.actions.close();
    f = flow(FakeSource(ShotTaken(file), copies: false));
    await f.take();
    await f.actions.close();
    f = flow(FakeSource(const ShotCancelled()));
    await f.take();
    expect(shots(), isEmpty);
  });

  test('incognito: none, though the clipboard still gets the copy; no marks copy the original without a render', () async {
    paused = true;
    final f = flow(FakeSource(ShotTaken(file), copy: gnomeCopy));
    await f.take();
    await f.actions.copy(close: true);
    expect(renders, isEmpty);
    expect(written.single.length, png.length);
    expect(shots(), isEmpty);
  });

  test('stuck: no portal says so, ends the hold, and brings the panel back; a cancel only when it came from the panel', () async {
    window.open();
    var f = flow(FakeSource(const ShotFailed('Screenshots need the desktop portal')));
    await f.take(fromPanel: true);
    expect((model.toast?.text, f.busy, window.mode.value), ('Screenshots need the desktop portal', false, WindowMode.panel));
    f = flow(FakeSource(const ShotFailed('Screenshots need the desktop portal')));
    window._mode.value = WindowMode.hidden;
    await f.take();
    expect(notes, ['Screenshots need the desktop portal']);
    events.clear();
    await flow(FakeSource(const ShotCancelled())).take();
    expect(events, ['hide', 'capture']);
    await flow(FakeSource(const ShotCancelled())).take(fromPanel: true);
    expect(events.last, 'show');
  });

  test('while editing, take focuses the editor; a take during a capture is ignored', () async {
    final gate = Completer<void>();
    final f = flow(FakeSource(ShotTaken(file), gate: gate));
    final first = f.take();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await f.take(); // during the capture
    gate.complete();
    await first;
    expect(events.where((e) => e == 'capture').length, 1);
    await f.take();
    expect(events.last, 'focus');
    await f.actions.close();
  });

  test('save: next to the original, again over the same file, no .part; a read-only folder says why', () async {
    final f = flow(FakeSource(ShotTaken(file)));
    await f.take();
    await f.actions.save();
    final saved = '${tmp.path}/Screenshot From 2026-11-07 10-11-12 (annotated).png';
    expect((File(saved).existsSync(), f.session.value!.model.status.text), (true, 'Saved to Screenshot From 2026-11-07 10-11-12 (annotated).png'));
    await f.actions.save();
    expect(tmp.listSync().where((e) => e.path.contains('annotated')).length, 1);
    expect(tmp.listSync().where((e) => e.path.endsWith('.part')), isEmpty);
    await f.actions.close();
    final ro = Directory('${tmp.path}/ro')..createSync();
    final roFile = '${ro.path}/shot.png';
    File(roFile).writeAsBytesSync(png);
    Process.runSync('chmod', ['555', ro.path]);
    addTearDown(() => Process.runSync('chmod', ['755', ro.path]));
    final g = flow(FakeSource(ShotTaken(roFile)));
    await g.take();
    await g.actions.save();
    expect(g.session.value!.model.status.kind, EditorStatusKind.error);
    expect(g.session.value!.model.status.text, startsWith('Couldn’t save: Permission denied'));
    await g.actions.close();
  });

  test('a temporary shot file is deleted once read', () async {
    final temp = '${tmp.path}/tmp-shot.png';
    File(temp).writeAsBytesSync(png);
    final f = flow(FakeSource(ShotTaken(temp, temporary: true)));
    await f.take();
    expect((File(temp).existsSync(), f.session.value!.hasOriginal), (false, false));
    await f.actions.close();
  });

  // M6 final review I4: the held read outlasts a quick Esc.
  test("a quick Esc still keeps GNOME's shot once the held read finishes; a later copy is the person's own", () async {
    fakeClip.imageDelay = const Duration(milliseconds: 300);
    final got = <CapturedClip>[];
    watcher.clips.listen(got.add);
    final f = flow(FakeSource(ShotTaken(file), copy: gnomeCopy));
    await f.take();
    await f.actions.close(); // at once
    expect(shots().single.byteSize, png.length);
    fakeClip
      ..imageDelay = Duration.zero
      // The same size, after the capture (another image): not dropped.
      ..image = ImageRead(png: Uint8List.fromList([8]), thumb: Uint8List(1), width: 64, height: 40, sha256: 'later')
      ..emitChange();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(got.whereType<CapturedImage>(), hasLength(1));
  });

  // I3: a mark made while a save renders isn't in the file, so it stays unsaved.
  test('a mark made while saving stays unsaved; saving shows busy', () async {
    final gate = Completer<void>();
    messenger.setMockMethodCallHandler(const MethodChannel('clippy/shot'), (call) async {
      if (call.method == 'preview') return {'png': await pngOf(32, 20), 'width': 64, 'height': 40, 'thumb': Uint8List.fromList([6])};
      await gate.future;
      return {'png': Uint8List.fromList([1, 2, 3]), 'thumb': Uint8List.fromList([4]), 'width': 64, 'height': 40, 'sha256': 'r'};
    });
    final f = flow(FakeSource(ShotTaken(file)));
    await f.take();
    final m = f.session.value!.model;
    void mark() => m
      ..begin(const ui.Offset(1, 1))
      ..end();
    mark();
    final saving = f.actions.save();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(m.status.kind, EditorStatusKind.busy);
    mark(); // during the render
    expect(m.status.kind, EditorStatusKind.busy); // a finished stroke doesn't clear it
    gate.complete();
    await saving;
    expect((m.status.kind, m.unsaved), (EditorStatusKind.saved, true));
    await f.actions.close();
  });

  // C1: the window manager's close is Esc's rule, never a quit.
  test("the window manager's close: at once with nothing unsaved; with marks, a second close", () async {
    var f = flow(FakeSource(ShotTaken(file)));
    await f.take();
    f.requestClose();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect((f.editing, events.last), (false, 'close'));
    f = flow(FakeSource(ShotTaken(file)));
    await f.take();
    f.session.value!.model
      ..begin(const ui.Offset(1, 1))
      ..end();
    f.requestClose();
    expect(f.session.value!.model.status.text, 'Close again to discard your marks');
    expect(f.editing, true);
    f.requestClose();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(f.editing, false);
  });

  // m1: a failure after the shot was read is seen, and GNOME's copy kept.
  test('a preview that fails brings the panel back with why, and keeps the held shot', () async {
    messenger.setMockMethodCallHandler(const MethodChannel('clippy/shot'), (call) async {
      throw PlatformException(code: 'too-large');
    });
    window.open();
    await flow(FakeSource(ShotTaken(file), copy: gnomeCopy)).take(fromPanel: true);
    expect(window.mode.value, WindowMode.panel);
    expect(model.toast?.text, 'This screenshot is too large to edit');
    expect(shots(), hasLength(1));
  });
}
