import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ui/primitives.dart';
import '../ui/tokens.dart';

/// Settings' controls (plan 2b Call 2): none are drawn in the designs, so
/// they're v2 primitives, 28 high with a 4 px radius. Each takes focus when
/// clicked, so the keyboard carries on from the mouse.

/// History size's steps: v0.4.2's choices, so a saved size is one of them.
const historySteps = [50, 100, 250, 500, 1000, 2500, 5000, 10000];

/// 10000 → "10 000" (a thin space would be finer; the design uses a space).
String groupDigits(int n) {
  final s = '$n';
  final out = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) out.write(' ');
    out.write(s[i]);
  }
  return out.toString();
}

/// A focusable control: a focus ring, and its own keys.
class _Control extends StatefulWidget {
  const _Control({required this.builder, this.onKey, this.onTap});
  final Widget Function(BuildContext context, bool focused) builder;
  final KeyEventResult Function(KeyEvent e)? onKey;
  final VoidCallback? onTap;

  @override
  State<_Control> createState() => _ControlState();
}

class _ControlState extends State<_Control> {
  final _node = FocusNode(debugLabel: 'settings-control');

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
        focusNode: _node,
        onFocusChange: (_) => setState(() {}),
        onKeyEvent: (_, e) => widget.onKey?.call(e) ?? KeyEventResult.ignored,
        // Any press inside takes focus, whichever part handles the tap.
        child: Listener(
          onPointerDown: (_) => _node.requestFocus(),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: MouseRegion(cursor: SystemMouseCursors.click, child: widget.builder(context, _node.hasFocus)),
          ),
        ),
      );
}

bool _down(KeyEvent e) => e is KeyDownEvent || e is KeyRepeatEvent;

/// The focus ring. Always a decoration, with no border while unfocused: a
/// Container that gains a foregroundDecoration wraps its child in a new
/// DecoratedBox, which rebuilds everything under it. The press that focuses a
/// control would then lose its tap (the owner had to click twice).
BoxDecoration _ring(ClippyColors c, bool focused, {double radius = 4}) =>
    BoxDecoration(borderRadius: BorderRadius.circular(radius), border: focused ? Border.all(color: c.sel) : null);

/// On or off: a 28 × 16 track, `ink(.16)` off and `pri` on, a 12 px knob.
class SettingsToggle extends StatelessWidget {
  const SettingsToggle({super.key, required this.value, required this.onChanged, this.enabled = true});
  final bool value;
  final ValueChanged<bool> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    return _Control(
      onTap: enabled ? () => onChanged(!value) : null,
      onKey: (e) {
        if (enabled && _down(e) && (e.logicalKey == LogicalKeyboardKey.space || e.logicalKey == LogicalKeyboardKey.enter)) {
          onChanged(!value);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      builder: (context, focused) => Opacity(
        opacity: enabled ? 1 : 0.4,
        child: Container(
        padding: const EdgeInsets.all(2),
        foregroundDecoration: _ring(c, focused, radius: 10),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: 28,
          height: 16,
          padding: const EdgeInsets.all(2),
          alignment: value ? Alignment.centerRight : Alignment.centerLeft,
          decoration: BoxDecoration(color: value ? c.pri : c.ink(0.16), borderRadius: BorderRadius.circular(8)),
          child: Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(shape: BoxShape.circle, color: value ? c.prifg : c.fg),
          ),
        ),
      ),
      ),
    );
  }
}

/// One of a row of choices, moved with ← →.
KeyEventResult _arrows<T>(KeyEvent e, List<T> all, T value, ValueChanged<T> onChanged) {
  if (!_down(e)) return KeyEventResult.ignored;
  final d = switch (e.logicalKey) {
    LogicalKeyboardKey.arrowLeft => -1,
    LogicalKeyboardKey.arrowRight => 1,
    _ => 0,
  };
  if (d == 0) return KeyEventResult.ignored;
  final at = all.indexOf(value);
  final next = (at + d).clamp(0, all.length - 1);
  if (next != at) onChanged(all[next]);
  return KeyEventResult.handled;
}

/// The four layouts as 96 × 36 schematic thumbnails (Call 2).
class LayoutPicker extends StatelessWidget {
  const LayoutPicker({super.key, required this.value, required this.onChanged, this.enabled = true});
  final String value;
  final ValueChanged<String> onChanged;
  final bool enabled;

  static const layouts = [('cards', 'Cards'), ('mosaic', 'Mosaic'), ('sectioned', 'Sectioned'), ('spotlight', 'Spotlight')];

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    return _Control(
      onKey: (e) => enabled ? _arrows(e, [for (final l in layouts) l.$1], value, onChanged) : KeyEventResult.ignored,
      builder: (context, focused) => Opacity(
        opacity: enabled ? 1 : 0.4,
        child: Container(
          padding: const EdgeInsets.all(2),
          foregroundDecoration: _ring(c, focused),
          child: Wrap(spacing: 10, runSpacing: 8, children: [
            for (final (id, label) in layouts)
              GestureDetector(
                key: ValueKey('layout-thumb-$id'),
                behavior: HitTestBehavior.opaque,
                onTap: enabled ? () => onChanged(id) : null,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Container(
                    width: 96,
                    height: 36,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: id == value ? c.ring : c.ink(0.12), width: id == value ? 1.5 : 1),
                    ),
                    child: CustomPaint(painter: _ThumbPainter(id, c.ink(id == value ? 0.5 : 0.22))),
                  ),
                  const SizedBox(height: 4),
                  Text(label,
                      style: ClippyText.sans(12, color: id == value ? c.fg : c.ink(c.t2),
                          weight: id == value ? FontWeight.w500 : FontWeight.w400)),
                ]),
              ),
          ]),
        ),
      ),
    );
  }
}

/// Each layout's shape in a few boxes.
class _ThumbPainter extends CustomPainter {
  _ThumbPainter(this.kind, this.ink);
  final String kind;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = ink;
    void box(double x, double y, double w, double h) =>
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), const Radius.circular(1.5)), p);
    switch (kind) {
      case 'cards':
        box(6, 6, 22, 24);
        for (var i = 0; i < 4; i++) {
          box(32 + i * 15.0, 9, 12, 18);
        }
      case 'mosaic':
        box(6, 6, 12, 24);
        for (var i = 0; i < 4; i++) {
          box(21 + i * 18.0, 6, 15, 10.5);
          box(21 + i * 18.0, 19.5, 15, 10.5);
        }
      case 'sectioned':
        for (var col = 0; col < 4; col++) {
          for (var row = 0; row < 4; row++) {
            box(6 + col * 22.0, 7 + row * 6.0, 18, 3);
          }
        }
      case 'spotlight':
        for (var row = 0; row < 4; row++) {
          box(6, 7 + row * 6.0, 26, 3);
        }
        box(36, 6, 34, 24);
        for (var row = 0; row < 3; row++) {
          box(74, 7 + row * 6.0, 16, 3);
        }
    }
  }

  @override
  bool shouldRepaint(_ThumbPainter old) => old.kind != kind || old.ink != ink;
}

/// The accent presets as 20 px swatches; the chosen one ringed.
class AccentSwatches extends StatelessWidget {
  const AccentSwatches({super.key, required this.presets, required this.value, required this.onChanged});
  final List<({String name, String hex})> presets;
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    final hexes = [for (final p in presets) p.hex];
    return _Control(
      onKey: (e) => _arrows(e, hexes, hexes.contains(value) ? value : hexes.first, onChanged),
      builder: (context, focused) => Container(
        padding: const EdgeInsets.all(2),
        foregroundDecoration: _ring(c, focused),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          for (final (i, p) in presets.indexed) ...[
            if (i > 0) const SizedBox(width: 8),
            Tooltip(
              message: p.name,
              child: GestureDetector(
                key: ValueKey('accent-${p.name}'),
                onTap: () => onChanged(p.hex),
                child: Container(
                  width: 24,
                  height: 24,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: p.hex == value ? c.fg : const Color(0x00000000), width: 1.5),
                  ),
                  child: Container(
                    width: 18,
                    height: 18,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Color(0xFF000000 | int.parse(p.hex.substring(1), radix: 16)),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ]),
      ),
    );
  }
}

/// One of a few: the header's tabs at 13 px with the 2 px `ring` underline.
class SettingsSegmented<T> extends StatelessWidget {
  const SettingsSegmented({super.key, required this.options, required this.value, required this.onChanged,
      this.enabled = true});
  final List<(T, String)> options;
  final T value;
  final ValueChanged<T> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    final at = options.indexWhere((o) => o.$1 == value);
    return _Control(
      onKey: (e) {
        if (!enabled || !_down(e)) return KeyEventResult.ignored;
        final d = switch (e.logicalKey) {
          LogicalKeyboardKey.arrowLeft => -1,
          LogicalKeyboardKey.arrowRight => 1,
          _ => 0,
        };
        if (d == 0) return KeyEventResult.ignored;
        final next = (at + d).clamp(0, options.length - 1);
        if (next != at) onChanged(options[next].$1);
        return KeyEventResult.handled;
      },
      builder: (context, focused) => Opacity(
        opacity: enabled ? 1 : 0.4,
        child: Container(
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          foregroundDecoration: _ring(c, focused),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            for (final (i, (v, label)) in options.indexed) ...[
              if (i > 0) const SizedBox(width: 16),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: enabled ? () => onChanged(v) : null,
                child: SizedBox(
                  height: 28,
                  child: Stack(alignment: Alignment.center, children: [
                    Text(label,
                        style: ClippyText.sans(13,
                            weight: v == value ? FontWeight.w500 : FontWeight.w400,
                            color: v == value ? c.fg : c.ink(c.t2))),
                    if (v == value)
                      Positioned(left: 0, right: 0, bottom: 0, child: Container(height: 2, color: c.ring)),
                  ]),
                ),
              ),
            ],
          ]),
        ),
      ),
    );
  }
}

/// − and + around a tabular number, through fixed [steps].
class SettingsStepper extends StatelessWidget {
  const SettingsStepper({super.key, required this.value, required this.steps, required this.onChanged});
  final int value;
  final List<int> steps;
  final ValueChanged<int> onChanged;

  int? get _lower => steps.reversed.where((s) => s < value).firstOrNull;
  int? get _higher => steps.where((s) => s > value).firstOrNull;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    Widget btn(String key, String glyph, int? to) => GestureDetector(
          key: ValueKey(key),
          behavior: HitTestBehavior.opaque,
          onTap: to == null ? null : () => onChanged(to),
          child: Container(
            width: 28,
            height: 28,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: c.ink(0.06), borderRadius: BorderRadius.circular(4)),
            child: Text(glyph, style: ClippyText.sans(15, color: to == null ? c.ink(c.t3 * 0.6) : c.fg)),
          ),
        );
    return _Control(
      onKey: (e) {
        if (!_down(e)) return KeyEventResult.ignored;
        final to = switch (e.logicalKey) {
          LogicalKeyboardKey.arrowLeft || LogicalKeyboardKey.minus => (_lower, true),
          LogicalKeyboardKey.arrowRight || LogicalKeyboardKey.equal || LogicalKeyboardKey.add => (_higher, true),
          _ => (null, false),
        };
        if (!to.$2) return KeyEventResult.ignored;
        if (to.$1 case final v?) onChanged(v);
        return KeyEventResult.handled;
      },
      builder: (context, focused) => Container(
        foregroundDecoration: _ring(c, focused),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          btn('step-down', '−', _lower),
          SizedBox(
            width: 64,
            child: Text(groupDigits(value),
                textAlign: TextAlign.center, style: ClippyText.sans(13, tabular: true, color: c.fg)),
          ),
          btn('step-up', '+', _higher),
        ]),
      ),
    );
  }
}

/// A line of text: `ink(.06)` fill, the `sel` outline when focused. Enter
/// and leaving the field both submit.
class SettingsTextInput extends StatefulWidget {
  const SettingsTextInput({super.key, required this.value, required this.onSubmitted, this.hint = '', this.error,
      this.width = 200, this.mono = false, this.autofocus = false, this.onChanged, this.onEnter, this.obscure = false});

  /// A password field.
  final bool obscure;
  final String value;
  final ValueChanged<String> onSubmitted;

  /// Every edit, and every Enter (a form of several fields saves on Enter).
  final ValueChanged<String>? onChanged;
  final VoidCallback? onEnter;
  final String hint;
  final String? error;
  final double width;
  final bool mono;
  final bool autofocus;

  @override
  State<SettingsTextInput> createState() => _SettingsTextInputState();
}

class _SettingsTextInputState extends State<SettingsTextInput> {
  late final _text = TextEditingController(text: widget.value);
  final _node = FocusNode(debugLabel: 'settings-input');

  /// What was last handed out, so Enter and then leaving don't submit twice.
  late String _last = widget.value;

  void _submit(String text) {
    if (text == _last) return;
    _last = text;
    widget.onSubmitted(text);
  }

  @override
  void initState() {
    super.initState();
    _node.addListener(() {
      setState(() {});
      if (!_node.hasFocus) _submit(_text.text);
    });
    // TextField's own autofocus gives way when something already has focus,
    // and in Settings something always does.
    if (widget.autofocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _node.requestFocus();
      });
    }
  }

  @override
  void didUpdateWidget(SettingsTextInput old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) {
      _last = widget.value;
      if (!_node.hasFocus) _text.text = widget.value;
    }
  }

  @override
  void dispose() {
    _text.dispose();
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    final style = widget.mono ? ClippyText.mono(13, color: c.fg) : ClippyText.sans(13, color: c.fg);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Container(
        width: widget.width,
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        alignment: Alignment.centerLeft,
        decoration: BoxDecoration(
          color: c.ink(0.06),
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: _node.hasFocus ? c.sel : const Color(0x00000000)),
        ),
        child: TextField(
          controller: _text,
          focusNode: _node,
          obscureText: widget.obscure,
          style: style,
          cursorColor: c.ring,
          cursorWidth: 1.5,
          onTapOutside: (_) => _node.unfocus(),
          // On Linux an unhandled Enter "completes" a field and drops its
          // focus; Enter here submits and stays.
          onEditingComplete: () {},
          onChanged: widget.onChanged,
          onSubmitted: (text) {
            _submit(text);
            widget.onEnter?.call();
          },
          decoration: InputDecoration.collapsed(hintText: widget.hint, hintStyle: style.copyWith(color: c.ink(c.t3))),
        ),
      ),
      if (widget.error case final e?) ...[
        const SizedBox(width: 10),
        Text(e, style: ClippyText.sans(12, color: c.warnt)),
      ],
    ]);
  }
}

/// A keycap: an `ink(.08)` box with a 12 px label.
class Keycap extends StatelessWidget {
  const Keycap(this.label, {super.key});
  final String label;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    return Container(
      height: 22,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      alignment: Alignment.center,
      decoration: BoxDecoration(color: c.ink(0.08), borderRadius: BorderRadius.circular(4)),
      child: Text(label, style: ClippyText.sans(12, weight: FontWeight.w500, color: c.fg)),
    );
  }
}

/// An Electron accelerator ("Ctrl+Alt+Shift+V") from what's held, or null
/// when the chord would hijack typing: a key needs a modifier unless it's an
/// F-key (v0.4.2's HotkeyField, PX-06), and Shift alone isn't one (plan 7
/// Call 10: v0.4.2 took Shift+A, and GNOME then took every capital A).
String? chordOf({required bool ctrl, required bool alt, required bool shift, required bool meta, required String key}) {
  final mods = [if (ctrl) 'Ctrl', if (alt) 'Alt', if (shift) 'Shift', if (meta) 'Super'];
  if (!ctrl && !alt && !meta && !RegExp(r'^F\d{1,2}$').hasMatch(key)) return null;
  return [...mods, key].join('+');
}

/// Shown when Shift and a key are pressed: Shift alone isn't a modifier here.
const shiftOnlyHint = 'Add Ctrl, Alt or Super';

final _modifierKeys = {
  LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.controlRight, LogicalKeyboardKey.shiftLeft,
  LogicalKeyboardKey.shiftRight, LogicalKeyboardKey.altLeft, LogicalKeyboardKey.altRight, LogicalKeyboardKey.metaLeft,
  LogicalKeyboardKey.metaRight, LogicalKeyboardKey.superKey,
};

/// A key's accelerator name. Letters and digits come from the physical key,
/// so Shift doesn't turn "1" into "!".
String? acceleratorKey(KeyEvent e) {
  final usb = e.physicalKey.usbHidUsage;
  if (usb >= 0x00070004 && usb <= 0x0007001d) return String.fromCharCode(0x41 + usb - 0x00070004);
  if (usb >= 0x0007001e && usb <= 0x00070026) return '${usb - 0x0007001e + 1}';
  if (usb == 0x00070027) return '0';
  final k = e.logicalKey;
  final names = {
    LogicalKeyboardKey.space: 'Space', LogicalKeyboardKey.arrowUp: 'Up', LogicalKeyboardKey.arrowDown: 'Down',
    LogicalKeyboardKey.arrowLeft: 'Left', LogicalKeyboardKey.arrowRight: 'Right', LogicalKeyboardKey.enter: 'Enter',
    LogicalKeyboardKey.backspace: 'Backspace', LogicalKeyboardKey.delete: 'Delete', LogicalKeyboardKey.tab: 'Tab',
    LogicalKeyboardKey.escape: 'Esc', LogicalKeyboardKey.home: 'Home', LogicalKeyboardKey.end: 'End',
    LogicalKeyboardKey.pageUp: 'PageUp', LogicalKeyboardKey.pageDown: 'PageDown', LogicalKeyboardKey.insert: 'Insert',
  };
  if (names[k] case final n?) return n;
  final label = k.keyLabel;
  if (RegExp(r'^F\d{1,2}$').hasMatch(label)) return label;
  if (label.length == 1) return label.toUpperCase();
  return null;
}

/// A shortcut: keycaps, then Change (or Set) and, for optional chords,
/// Clear (PX-07). Change listens for the next chord; Esc cancels.
class ShortcutField extends StatefulWidget {
  const ShortcutField({super.key, required this.chord, required this.onChanged, this.optional = false,
      this.onCapturing});
  final String chord;
  final ValueChanged<String> onChanged;
  final bool optional;
  final ValueChanged<bool>? onCapturing;

  @override
  State<ShortcutField> createState() => _ShortcutFieldState();
}

class _ShortcutFieldState extends State<ShortcutField> {
  final _node = FocusNode(debugLabel: 'shortcut-capture');
  bool _capturing = false;
  String _partial = '';

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  void _capture(bool on) {
    setState(() {
      _capturing = on;
      _partial = '';
    });
    widget.onCapturing?.call(on);
    if (on) _node.requestFocus();
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (!_capturing) {
      // Only when the field itself has focus: Enter on its Clear or Change
      // button bubbles up here too (final review).
      if (_node.hasPrimaryFocus &&
          _down(e) &&
          (e.logicalKey == LogicalKeyboardKey.enter || e.logicalKey == LogicalKeyboardKey.space)) {
        _capture(true);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    final keys = HardwareKeyboard.instance;
    if (e is KeyDownEvent) {
      if (e.logicalKey == LogicalKeyboardKey.escape &&
          !keys.isControlPressed && !keys.isAltPressed && !keys.isShiftPressed) {
        _capture(false);
        return KeyEventResult.handled;
      }
      if (!_modifierKeys.contains(e.logicalKey)) {
        final key = acceleratorKey(e);
        final chord = key == null
            ? null
            : chordOf(
                ctrl: keys.isControlPressed, alt: keys.isAltPressed, shift: keys.isShiftPressed,
                meta: keys.isMetaPressed, key: key);
        if (chord != null) {
          _capture(false);
          widget.onChanged(chord);
          return KeyEventResult.handled;
        }
        if (key != null && keys.isShiftPressed) {
          setState(() => _partial = shiftOnlyHint);
          return KeyEventResult.handled;
        }
      }
    }
    // The hint stays until a modifier changes (the letter's key-up isn't one).
    if (_partial == shiftOnlyHint && !_modifierKeys.contains(e.logicalKey)) return KeyEventResult.handled;
    // Show what's held so far.
    final held = [
      if (keys.isControlPressed) 'Ctrl', if (keys.isAltPressed) 'Alt', if (keys.isShiftPressed) 'Shift',
      if (keys.isMetaPressed) 'Super',
    ].join(' ');
    if (held != _partial) setState(() => _partial = held);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    final Widget shown;
    if (_capturing) {
      shown = Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 6, height: 6, decoration: BoxDecoration(shape: BoxShape.circle, color: c.ring)),
        const SizedBox(width: 6),
        Text(_partial.isEmpty ? 'Press keys…' : (_partial == shiftOnlyHint ? _partial : '$_partial …'),
            style: ClippyText.sans(12, color: c.fg)),
      ]);
    } else if (widget.chord.isEmpty) {
      shown = Text('Not set', style: ClippyText.sans(12, color: c.ink(c.t3)));
    } else {
      final parts = widget.chord.split('+');
      shown = Row(mainAxisSize: MainAxisSize.min, children: [
        for (final (i, p) in parts.indexed) ...[if (i > 0) const SizedBox(width: 4), Keycap(p)],
      ]);
    }
    return Focus(
      focusNode: _node,
      onKeyEvent: _onKey,
      onFocusChange: (has) {
        if (!has && _capturing) _capture(false);
        setState(() {});
      },
      child: Container(
        height: 28,
        foregroundDecoration: _ring(c, _node.hasFocus && !_capturing),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          shown,
          const SizedBox(width: 8),
          TextBtn(_capturing ? 'Cancel' : widget.chord.isEmpty ? 'Set' : 'Change', onPressed: () => _capture(!_capturing)),
          if (widget.optional && widget.chord.isNotEmpty && !_capturing)
            TextBtn('Clear', onPressed: () => widget.onChanged('')),
        ]),
      ),
    );
  }
}
