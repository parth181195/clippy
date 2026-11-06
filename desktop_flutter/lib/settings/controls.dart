import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ui/primitives.dart';
import '../ui/tokens.dart';

/// Settings' controls (plan 2b Call 2): none are drawn in the designs, so
/// they're v2 primitives, 28 high with a 4 px radius. Each takes focus when
/// clicked, so the keyboard carries on from the mouse.

/// History size's steps (Call 2), as v0.4.2 allowed 50–10 000.
const historySteps = [50, 100, 200, 500, 1000, 2000, 5000, 10000];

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

BoxDecoration? _ring(ClippyColors c, bool focused, {double radius = 4}) => focused
    ? BoxDecoration(borderRadius: BorderRadius.circular(radius), border: Border.all(color: c.sel))
    : null;

/// On or off: a 28 × 16 track, `ink(.16)` off and `pri` on, a 12 px knob.
class SettingsToggle extends StatelessWidget {
  const SettingsToggle({super.key, required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    return _Control(
      onTap: () => onChanged(!value),
      onKey: (e) {
        if (_down(e) && (e.logicalKey == LogicalKeyboardKey.space || e.logicalKey == LogicalKeyboardKey.enter)) {
          onChanged(!value);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      builder: (context, focused) => Container(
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
      this.width = 200, this.mono = false, this.autofocus = false});
  final String value;
  final ValueChanged<String> onSubmitted;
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
          autofocus: widget.autofocus,
          style: style,
          cursorColor: c.ring,
          cursorWidth: 1.5,
          onTapOutside: (_) => _node.unfocus(),
          onSubmitted: _submit,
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
/// F-key (v0.4.2's HotkeyField, PX-06).
String? chordOf({required bool ctrl, required bool alt, required bool shift, required bool meta, required String key}) {
  final mods = [if (ctrl) 'Ctrl', if (alt) 'Alt', if (shift) 'Shift', if (meta) 'Super'];
  if (mods.isEmpty && !RegExp(r'^F\d{1,2}$').hasMatch(key)) return null;
  return [...mods, key].join('+');
}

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
      if (_down(e) && (e.logicalKey == LogicalKeyboardKey.enter || e.logicalKey == LogicalKeyboardKey.space)) {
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
      }
    }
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
        Text(_partial.isEmpty ? 'Press keys…' : '$_partial …', style: ClippyText.sans(12, color: c.fg)),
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
