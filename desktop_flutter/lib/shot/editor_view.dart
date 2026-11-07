import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../settings/controls.dart';
import '../ui/primitives.dart';
import '../ui/tokens.dart';
import 'editor_layout.dart';
import 'editor_model.dart';
import 'stroke.dart';

/// What the editor's buttons and keys do (plan 6 Call 6).
class EditorActions {
  const EditorActions({required this.copy, required this.save, required this.close});
  final Future<void> Function({required bool close}) copy;
  final Future<void> Function() save, close;
}

/// A stroke's paint on the canvas, as the native render draws it (Call 4).
Paint strokePaint(ShotStroke s, double scale) => Paint()
  ..style = PaintingStyle.stroke
  ..strokeWidth = s.width * scale
  ..strokeCap = s.tool == ShotTool.pen ? StrokeCap.round : StrokeCap.square
  ..strokeJoin = StrokeJoin.round
  ..color = s.colour.withValues(alpha: s.tool == ShotTool.pen ? 1 : highlighterAlpha);

/// The screenshot editor (brief §4E, plan 6 Calls 5, 6 and 8): the toolbar
/// and the canvas. It owns [preview] and disposes it on unmount.
class ShotEditorView extends StatefulWidget {
  const ShotEditorView({super.key, required this.model, required this.preview, required this.hasOriginal, required this.on});
  final EditorModel model;
  final ui.Image preview;
  final bool hasOriginal;
  final EditorActions on;

  @override
  State<ShotEditorView> createState() => _ShotEditorViewState();
}

class _ShotEditorViewState extends State<ShotEditorView> {
  final _focus = FocusNode(debugLabel: 'shot-editor');
  Timer? _discard;

  EditorModel get m => widget.model;

  @override
  void dispose() {
    _discard?.cancel();
    _focus.dispose();
    widget.preview.dispose(); // the preview's pixels go with the editor (Review Focus 5)
    super.dispose();
  }

  bool get _busy => m.status.kind == EditorStatusKind.busy;

  Future<void> _copy({required bool close}) async {
    if (_busy) return; // a second Enter makes no second clip
    await widget.on.copy(close: close);
  }

  Future<void> _save() async {
    if (_busy) return;
    await widget.on.save();
  }

  /// Esc: closes at once with nothing unsaved; with marks, a second Esc
  /// within 3 s (Call 6).
  void _escape() {
    if (!m.unsaved || m.status.kind == EditorStatusKind.confirmDiscard) {
      _discard?.cancel();
      unawaited(widget.on.close());
      return;
    }
    m.setStatus(const EditorStatus(EditorStatusKind.confirmDiscard, 'Esc again to discard your marks'));
    _discard?.cancel();
    _discard = Timer(const Duration(seconds: 3), () {
      if (mounted && m.status.kind == EditorStatusKind.confirmDiscard) m.setStatus(const EditorStatus(EditorStatusKind.idle));
    });
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored; // action keys never repeat
    final k = e.logicalKey, keys = HardwareKeyboard.instance;
    final ctrl = keys.isControlPressed, shift = keys.isShiftPressed;
    // While a copy or save renders, nothing else starts (M6 review I3).
    if (_busy) return KeyEventResult.handled;
    if (k == LogicalKeyboardKey.escape) {
      _escape();
      return KeyEventResult.handled;
    }
    // A focused button (Tab, or a click on Pen) presses itself on Enter or
    // Space; every other key is the editor's, whatever has focus (M6 review I1).
    if (FocusManager.instance.primaryFocus != _focus &&
        (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter || k == LogicalKeyboardKey.space)) {
      return KeyEventResult.ignored;
    }
    void act(void Function() f) => f();
    switch (k) {
      case LogicalKeyboardKey.keyP when !ctrl:
        act(() => m.setTool(ShotTool.pen));
      case LogicalKeyboardKey.keyH when !ctrl:
        act(() => m.setTool(ShotTool.highlighter));
      case LogicalKeyboardKey.digit1 || LogicalKeyboardKey.digit2 || LogicalKeyboardKey.digit3 || LogicalKeyboardKey.digit4
          when !ctrl:
        m.setColour(int.parse(k.keyLabel) - 1);
      case LogicalKeyboardKey.keyZ when ctrl && shift:
        m.redo();
      case LogicalKeyboardKey.keyZ when ctrl:
        m.undo();
      case LogicalKeyboardKey.keyY when ctrl:
        m.redo();
      case LogicalKeyboardKey.keyC when ctrl:
        unawaited(_copy(close: false));
      case LogicalKeyboardKey.keyS when ctrl:
        unawaited(_save());
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
        unawaited(_copy(close: true));
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: Container(
        // Borders in front, so they take no room from the canvas (M6 review I2).
        decoration: BoxDecoration(color: c.bg),
        foregroundDecoration: BoxDecoration(border: Border.all(color: c.ink(0.14))),
        child: ListenableBuilder(
          listenable: m,
          builder: (context, _) => Column(children: [
            _toolbar(c),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(editorPadding),
                child: Center(child: _canvas(c)),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _toolbar(ClippyColors c) {
    final status = m.status;
    final warn = status.kind == EditorStatusKind.confirmDiscard || status.kind == EditorStatusKind.error;
    final caption = switch (status.kind) {
      EditorStatusKind.busy => 'Copying…',
      EditorStatusKind.copied => 'Copied',
      _ => status.text,
    };
    return Container(
      height: editorToolbar,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.ink(c.hl)))),
      child: Row(children: [
        SettingsSegmented<ShotTool>(
          options: const [(ShotTool.pen, 'Pen'), (ShotTool.highlighter, 'Highlighter')],
          value: m.tool,
          onChanged: m.setTool,
        ),
        const SizedBox(width: 12),
        for (final (i, colour) in shotColours.indexed) ...[
          KeyTooltip(
            label: 'Colour ${i + 1}',
            keys: '${i + 1}',
            child: Pressable(
              key: ValueKey('swatch-$i'),
              onPressed: () => m.setColour(i),
              builder: (context, hover) => Container(
                width: 24,
                height: 24,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                      color: m.colourIndexOf(m.tool) == i ? c.ring : const Color(0x00000000), width: 2),
                ),
                child: Container(
                    width: 20, height: 20, decoration: BoxDecoration(color: colour, borderRadius: BorderRadius.circular(4))),
              ),
            ),
          ),
          const SizedBox(width: 4),
        ],
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(caption,
                key: const ValueKey('editor-caption'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: ClippyText.sans(12, color: warn ? c.warnt : c.ink(c.t3))),
          ),
        ),
        KeyTooltip(
          label: m.canUndo ? 'Undo' : 'Nothing to undo',
          keys: m.canUndo ? 'Ctrl Z · redo Ctrl Shift Z' : '',
          child: TextBtn('Undo', onPressed: m.canUndo ? m.undo : null),
        ),
        KeyTooltip(
          label: 'Save',
          keys: widget.hasOriginal ? 'Ctrl S · next to the original' : 'Ctrl S · to Pictures/Screenshots',
          child: TextBtn('Save', onPressed: _busy ? null : _save),
        ),
        const SizedBox(width: 6),
        KeyTooltip(
          label: 'Copy',
          keys: 'Enter · copies and closes',
          child: PrimaryBtn(_busy && m.status.text == 'Copying…' ? 'Copying…' : 'Copy', keys: '↵', onPressed: _busy ? null : () => _copy(close: true)),
        ),
      ]),
    );
  }

  Widget _canvas(ClippyColors c) {
    final size = Size(m.shot.width * m.scale, m.shot.height * m.scale);
    return MouseRegion(
      cursor: SystemMouseCursors.precise,
      child: GestureDetector(
        key: const ValueKey('shot-canvas'),
        // The canvas takes the keys back on a press; nothing draws while a
        // copy or save renders (M6 review I1, I3).
        onPanStart: (d) {
          _focus.requestFocus();
          if (!_busy) m.begin(d.localPosition);
        },
        onPanUpdate: (d) => m.extend(d.localPosition),
        onPanEnd: (_) => m.end(),
        onTapDown: (d) {
          _focus.requestFocus();
          if (!_busy) m.begin(d.localPosition);
        },
        onTapUp: (_) => m.end(),
        child: Container(
          foregroundDecoration: BoxDecoration(border: Border.all(color: c.ink(0.13))),
          child: CustomPaint(size: size, painter: _ShotPainter(widget.preview, m.strokes, m.scale)),
        ),
      ),
    );
  }
}

class _ShotPainter extends CustomPainter {
  _ShotPainter(this.preview, this.strokes, this.scale);
  final ui.Image preview;
  final List<ShotStroke> strokes;
  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawImageRect(preview, Rect.fromLTWH(0, 0, preview.width.toDouble(), preview.height.toDouble()),
        Offset.zero & size, Paint()..filterQuality = FilterQuality.medium);
    for (final s in strokes) {
      final p = s.points;
      if (p.length < 2) continue;
      final path = Path()..moveTo(p[0] * scale, p[1] * scale);
      if (p.length == 2) {
        path.lineTo(p[0] * scale, p[1] * scale); // one point: a dot
      } else {
        for (var i = 2; i + 1 < p.length; i += 2) {
          path.lineTo(p[i] * scale, p[i + 1] * scale);
        }
      }
      canvas.drawPath(path, strokePaint(s, scale)); // one path: a highlighter never darkens itself
    }
  }

  @override
  bool shouldRepaint(_ShotPainter old) => true;
}
