import 'dart:ui';

import 'package:flutter/foundation.dart';

import 'stroke.dart';

/// Pen 4 and highlighter 22 logical px on screen, whatever the scale
/// (plan 6 Call 5).
const _screenWidth = {ShotTool.pen: 4.0, ShotTool.highlighter: 22.0};

enum EditorStatusKind { idle, busy, copied, saved, confirmDiscard, error }

class EditorStatus {
  const EditorStatus(this.kind, [this.text = '']);
  final EditorStatusKind kind;
  final String text;
}

/// The marks on a shot, in image pixels (plan 6 Call 4).
class EditorModel extends ChangeNotifier {
  EditorModel({required this.shot, required this.scale});

  /// The shot's size in image pixels; [scale]: canvas px per image px.
  final Size shot;
  final double scale;

  ShotTool _tool = ShotTool.pen;
  final _colour = {ShotTool.pen: 0, ShotTool.highlighter: 1};
  final _strokes = <ShotStroke>[], _redo = <ShotStroke>[];
  List<double>? _current;
  bool _unsaved = false;
  EditorStatus _status = const EditorStatus(EditorStatusKind.idle);

  ShotTool get tool => _tool;
  int colourIndexOf(ShotTool t) => _colour[t]!;
  Color colourOf(ShotTool t) => shotColours[_colour[t]!];

  void setTool(ShotTool t) {
    _tool = t;
    notifyListeners();
  }

  /// 1–4: the current tool's colour; each tool keeps its own.
  void setColour(int index) {
    _colour[_tool] = index.clamp(0, shotColours.length - 1);
    notifyListeners();
  }

  /// A canvas point in image pixels, clamped to the image.
  Offset toImage(Offset canvas) =>
      Offset((canvas.dx / scale).clamp(0, shot.width).toDouble(), (canvas.dy / scale).clamp(0, shot.height).toDouble());

  double widthOf(ShotTool t) => _screenWidth[t]! / scale;

  ShotStroke _stroke(List<double> pts) => ShotStroke(
      tool: _tool, colour: colourOf(_tool), width: widthOf(_tool), points: Float32List.fromList(pts));

  void begin(Offset canvas) {
    final p = toImage(canvas);
    _current = [p.dx, p.dy];
    notifyListeners();
  }

  void extend(Offset canvas) {
    final c = _current;
    if (c == null) return;
    final p = toImage(canvas);
    c.addAll([p.dx, p.dy]);
    notifyListeners();
  }

  void end() {
    final c = _current;
    if (c == null) return;
    _current = null;
    _strokes.add(_stroke(c));
    _redo.clear();
    _changed();
    // A copy or save still rendering keeps its "busy" (M6 review I3).
    if (_status.kind != EditorStatusKind.busy) _status = const EditorStatus(EditorStatusKind.idle);
    notifyListeners();
  }

  /// Bumped by every change to the marks: a copy or save takes the marks as
  /// of its start ([revision]), and only those (M6 review I3).
  int get revision => _revision;
  int _revision = 0;

  void _changed() {
    _revision++;
    _unsaved = true;
  }

  /// The finished strokes, then the one being drawn.
  List<ShotStroke> get strokes => [..._strokes, if (_current case final c?) _stroke(c)];
  List<ShotStroke> get finished => List.unmodifiable(_strokes);

  bool get canUndo => _strokes.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  void undo() {
    if (_strokes.isEmpty) return;
    _redo.add(_strokes.removeLast());
    _changed();
    notifyListeners();
  }

  void redo() {
    if (_redo.isEmpty) return;
    _strokes.add(_redo.removeLast());
    _changed();
    notifyListeners();
  }

  /// Marks since the last copy or save.
  bool get unsaved => _unsaved;
  EditorStatus get status => _status;

  void setStatus(EditorStatus s) {
    _status = s;
    notifyListeners();
  }

  /// A copy or save took the marks as of [atRevision] (the latest when
  /// null): marks made since stay unsaved.
  void markTaken(EditorStatus s, {int? atRevision}) {
    if (atRevision == null || atRevision == _revision) _unsaved = false;
    setStatus(s);
  }
}
