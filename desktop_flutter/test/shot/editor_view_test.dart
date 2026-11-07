import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:clippy_desktop/shot/editor_model.dart';
import 'package:clippy_desktop/shot/editor_view.dart';
import 'package:clippy_desktop/shot/stroke.dart';
import 'package:clippy_desktop/ui/primitives.dart';
import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final linux = TargetPlatformVariant.only(TargetPlatform.linux);
  late EditorModel m;
  final calls = <String>[];

  Future<ui.Image> image() async {
    final r = ui.PictureRecorder();
    Canvas(r).drawRect(const Rect.fromLTWH(0, 0, 100, 60), Paint()..color = const Color(0xFF283C50));
    return r.endRecording().toImage(100, 60);
  }

  Future<ui.Image> pump(WidgetTester t) async {
    calls.clear();
    m = EditorModel(shot: const Size(200, 120), scale: 0.5);
    t.view.physicalSize = const Size(1200, 400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final img = (await t.runAsync(image))!;
    await t.pumpWidget(MaterialApp(
      theme: clippyTheme(ClippyColors.oled()),
      home: Scaffold(
        body: ShotEditorView(
          model: m,
          preview: img,
          hasOriginal: true,
          on: EditorActions(
            copy: ({required bool close}) async {
              calls.add(close ? 'copy-close' : 'copy');
              m.markTaken(const EditorStatus(EditorStatusKind.copied));
            },
            save: () async {
              calls.add('save');
              m.markTaken(const EditorStatus(EditorStatusKind.saved, 'Saved to x.png'));
            },
            close: () async => calls.add('close'),
          ),
        ),
      ),
    ));
    await t.pump();
    return img;
  }

  Future<void> key(WidgetTester t, LogicalKeyboardKey k, {bool ctrl = false, bool shift = false}) async {
    if (ctrl) await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    if (shift) await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(k);
    if (shift) await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    if (ctrl) await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
  }

  Future<void> draw(WidgetTester t) async {
    final c = t.getRect(find.byKey(const ValueKey('shot-canvas')));
    final g = await t.startGesture(c.topLeft + const Offset(10, 10), kind: PointerDeviceKind.mouse);
    await g.moveBy(const Offset(30, 10));
    await g.up();
    await t.pump();
  }

  testWidgets('the keys reach their actions; a held Enter copies once', (t) async {
    await pump(t);
    await key(t, LogicalKeyboardKey.keyH);
    expect(m.tool, ShotTool.highlighter);
    await key(t, LogicalKeyboardKey.digit4);
    expect(m.colourOf(ShotTool.highlighter), shotColours[3]);
    await key(t, LogicalKeyboardKey.keyP);
    expect(m.tool, ShotTool.pen);
    await draw(t);
    expect(m.strokes, hasLength(1));
    await key(t, LogicalKeyboardKey.keyZ, ctrl: true);
    expect(m.strokes, isEmpty);
    await key(t, LogicalKeyboardKey.keyZ, ctrl: true, shift: true);
    expect(m.strokes, hasLength(1));
    await key(t, LogicalKeyboardKey.keyZ, ctrl: true);
    await key(t, LogicalKeyboardKey.keyY, ctrl: true);
    expect(m.strokes, hasLength(1));
    await key(t, LogicalKeyboardKey.keyC, ctrl: true);
    await key(t, LogicalKeyboardKey.keyS, ctrl: true);
    await t.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await t.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    await t.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    await t.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await t.pump();
    expect(calls, ['copy', 'save', 'copy-close']);
  }, variant: linux);

  testWidgets('Esc: closes at once when nothing is unsaved; with marks, a second Esc within 3 s', (t) async {
    await pump(t);
    await key(t, LogicalKeyboardKey.escape);
    expect(calls, ['close']);
    await pump(t);
    await draw(t);
    await key(t, LogicalKeyboardKey.escape);
    expect(find.text('Esc again to discard your marks'), findsOneWidget);
    expect(calls, isEmpty);
    await t.pump(const Duration(seconds: 4));
    expect(find.text('Esc again to discard your marks'), findsNothing);
    await key(t, LogicalKeyboardKey.escape);
    await key(t, LogicalKeyboardKey.escape);
    expect(calls, ['close']);
  }, variant: linux);

  testWidgets('a disabled Undo says why; the preview is disposed on unmount', (t) async {
    final img = await pump(t);
    final undo = t.widget<KeyTooltip>(find.ancestor(of: find.text('Undo'), matching: find.byType(KeyTooltip)).first);
    expect(undo.label, 'Nothing to undo');
    await t.pumpWidget(const SizedBox());
    expect(img.debugDisposed, true);
  }, variant: linux);

  test('a stroke paints as the native render draws it', () {
    final pen = strokePaint(ShotStroke(tool: ShotTool.pen, colour: shotColours[0], width: 8, points: Float32List(0)), 0.5);
    expect((pen.strokeWidth, pen.strokeCap, pen.strokeJoin, pen.color.a), (4, StrokeCap.round, StrokeJoin.round, 1.0));
    final hl = strokePaint(ShotStroke(tool: ShotTool.highlighter, colour: shotColours[1], width: 44, points: Float32List(0)), 0.5);
    expect((hl.strokeWidth, hl.strokeCap), (22, StrokeCap.square));
    expect(hl.color.a, closeTo(highlighterAlpha, 0.01));
  });

  // M6 final review I1: a click on the tool switch mustn't take the keys away.
  testWidgets('after clicking Highlighter the keys still work; the canvas takes focus back', (t) async {
    await pump(t);
    await t.tap(find.text('Highlighter'), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(m.tool, ShotTool.highlighter);
    await key(t, LogicalKeyboardKey.keyP);
    expect(m.tool, ShotTool.pen);
    await key(t, LogicalKeyboardKey.digit3);
    expect(m.colourOf(ShotTool.pen), shotColours[2]);
    await draw(t);
    await key(t, LogicalKeyboardKey.keyZ, ctrl: true);
    expect(m.strokes, isEmpty);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pump();
    expect(calls, ['copy-close']);
  }, variant: linux);

  // I2: the canvas paints at the planned size, and the pointer maps onto it.
  testWidgets('the canvas is exactly the planned size; its corner maps to the image corner', (t) async {
    await pump(t);
    final area = t.getRect(find.byKey(const ValueKey('shot-canvas')));
    final paint = t.getSize(find.descendant(of: find.byKey(const ValueKey('shot-canvas')), matching: find.byType(CustomPaint)));
    expect((area.size, paint), (const Size(100, 60), const Size(100, 60)));
    final g = await t.startGesture(area.bottomRight - const Offset(0.5, 0.5), kind: PointerDeviceKind.mouse);
    await g.up();
    await t.pump();
    final pts = m.strokes.single.points;
    expect(pts[0], closeTo(199, 1.01));
    expect(pts[1], closeTo(119, 1.01));
  }, variant: linux);

  testWidgets('Enter on a Tab-focused Save saves', (t) async {
    await pump(t);
    for (var i = 0; i < 20; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
      final ctx = FocusManager.instance.primaryFocus?.context;
      if (ctx != null && ctx.findAncestorWidgetOfExactType<TextBtn>()?.label == 'Save') break;
    }
    expect(FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<TextBtn>()?.label, 'Save');
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pump();
    expect(calls, ['save']);
  }, variant: linux);
}
