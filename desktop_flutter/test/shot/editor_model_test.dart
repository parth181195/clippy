import 'dart:ui';

import 'package:clippy_desktop/shot/editor_model.dart';
import 'package:clippy_desktop/shot/stroke.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  EditorModel model() => EditorModel(shot: const Size(2560, 1440), scale: 0.459375);

  test('canvas points map to image pixels, clamped; the pen is 4 screen px', () {
    final m = model();
    final p = m.toImage(const Offset(100, 50));
    expect(p.dx, closeTo(217.69, 0.01));
    expect(p.dy, closeTo(108.84, 0.01));
    expect(m.toImage(const Offset(-5, 9000)), const Offset(0, 1440));
    expect(m.widthOf(ShotTool.pen), closeTo(8.71, 0.01));
    m
      ..begin(const Offset(10, 10))
      ..extend(const Offset(20, 20))
      ..end();
    expect(m.strokes.single.width, closeTo(8.71, 0.01));
    expect(m.strokes.single.points.length, 4);
  });

  test('each tool keeps its colour; 1–4 set the current one', () {
    final m = model();
    expect((m.colourOf(ShotTool.pen), m.colourOf(ShotTool.highlighter)), (shotColours[0], shotColours[1]));
    m
      ..setTool(ShotTool.highlighter)
      ..setColour(3);
    expect((m.colourOf(ShotTool.pen), m.colourOf(ShotTool.highlighter)), (shotColours[0], shotColours[3]));
  });

  test('undo and redo; a new stroke clears redo; unsaved follows copies and saves', () {
    final m = model();
    void mark() => m
      ..begin(const Offset(1, 1))
      ..end();
    mark();
    mark();
    expect(m.unsaved, true);
    m.markTaken(const EditorStatus(EditorStatusKind.copied));
    expect(m.unsaved, false);
    m.undo();
    expect((m.strokes.length, m.canRedo, m.unsaved), (1, true, true));
    m.redo();
    expect(m.strokes.length, 2);
    m.undo();
    mark();
    expect((m.strokes.length, m.canRedo), (2, false));
  });

  test('a copy or save takes the marks as of its start; a stroke during busy keeps busy (M6 review I3)', () {
    final m = model()
      ..begin(const Offset(1, 1))
      ..end();
    final rev = m.revision;
    m.setStatus(const EditorStatus(EditorStatusKind.busy, 'Saving…'));
    m
      ..begin(const Offset(2, 2))
      ..end();
    expect(m.status.kind, EditorStatusKind.busy);
    m.markTaken(const EditorStatus(EditorStatusKind.saved), atRevision: rev);
    expect(m.unsaved, true);
    m.markTaken(const EditorStatus(EditorStatusKind.saved), atRevision: m.revision);
    expect(m.unsaved, false);
  });
}
