import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/settings_store.dart';
import '../panel/layouts/layout.dart';
import '../panel/panel_model.dart';
import '../ui/primitives.dart';
import '../ui/tokens.dart';

/// A section of Settings: its nav entry, its one-line description and its body.
class SettingsSectionDef {
  const SettingsSectionDef({required this.id, required this.title, required this.description, required this.build});

  /// Stored in `ui_settings_section`.
  final String id;
  final String title, description;
  final WidgetBuilder build;
}

/// v0.4.2 stored the section by its name ("Hotkeys", "Layout"); 0.5 by id.
String settingsSectionId(String stored) => switch (stored.toLowerCase()) {
      'hotkeys' => 'shortcuts',
      final s => s,
    };

/// Settings inside the panel (plan 2b Call 1): a 52 h header with Back, a
/// 200 px section list, a hairline, then the section. The footer is hidden.
/// ↑/↓ change the section and `L` cycles the layout unless a text field has
/// focus (PX-22, Call 14); Esc and Ctrl+, go back to the clips (PX-17).
class SettingsView extends StatefulWidget {
  const SettingsView({super.key, required this.model, required this.store, required this.sections,
      this.vertical = false});

  final PanelModel model;
  final SettingsStore store;
  final List<SettingsSectionDef> sections;

  /// Docked left or right: the nav wraps along the top (PX-23).
  final bool vertical;

  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> {
  final _focus = FocusNode(debugLabel: 'settings');

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_keepFocus);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_keepFocus);
    _focus.dispose();
    super.dispose();
  }

  /// When focus leaves Settings (a saved form closing its field, a click
  /// outside a field), it comes back here, so Esc and the arrows still work.
  void _keepFocus() {
    final p = FocusManager.instance.primaryFocus;
    if (p == _focus || (p != null && _focus.descendants.contains(p))) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final now = FocusManager.instance.primaryFocus;
      if (mounted && now != _focus && !(now != null && _focus.descendants.contains(now))) _focus.requestFocus();
    });
  }

  SettingsSectionDef get _current {
    final id = settingsSectionId(widget.store.value.uiSettingsSection);
    return widget.sections.where((s) => s.id == id).firstOrNull ?? widget.sections.first;
  }

  void _select(SettingsSectionDef s) {
    if (s.id != widget.store.value.uiSettingsSection) {
      widget.store.update((v) => v.copyWith(uiSettingsSection: s.id));
    }
  }

  /// Keys typed into a text field are the field's.
  static bool get _inTextField =>
      FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>() != null;

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.escape || (k == LogicalKeyboardKey.comma && keys.isControlPressed)) {
      if (e is KeyDownEvent) widget.model.closeSettings();
      return KeyEventResult.handled;
    }
    if (_inTextField || keys.isControlPressed || keys.isAltPressed || keys.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    if (k == LogicalKeyboardKey.arrowDown || k == LogicalKeyboardKey.arrowUp) {
      final all = widget.sections;
      final i = all.indexOf(_current);
      _select(all[(i + (k == LogicalKeyboardKey.arrowDown ? 1 : -1) + all.length) % all.length]);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.keyL && !keys.isShiftPressed && e is KeyDownEvent) {
      final s = widget.store.value;
      // Docked left or right the panel is a column whatever the setting.
      if (layoutFor(s) != PanelLayout.vertical) {
        widget.store.update((v) => v.copyWith(layout: nextLayout(v.layout)));
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    return ListenableBuilder(
      listenable: widget.store,
      builder: (context, _) {
        final current = _current;
        final nav = [
          for (final s in widget.sections)
            SettingsNavItem(title: s.title, selected: s == current, onTap: () => _select(s)),
        ];
        final section = KeyedSubtree(
          key: ValueKey('section-${current.id}'),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 14, 24, 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(current.title, style: ClippyText.sans(14, weight: FontWeight.w600, color: c.fg)),
              if (current.description.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(current.description, style: ClippyText.sans(12, color: c.ink(c.t3))),
              ],
              const SizedBox(height: 14),
              current.build(context),
            ]),
          ),
        );
        return Focus(
          key: const ValueKey('settings-view'),
          focusNode: _focus,
          onKeyEvent: _onKey,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Container(
              height: 52,
              padding: const EdgeInsets.only(left: 12, right: 20),
              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.ink(c.hl)))),
              child: Row(children: [
                Pressable(
                  key: const ValueKey('settings-back'),
                  onPressed: widget.model.closeSettings,
                  builder: (context, hover) => Container(
                    height: 32,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    decoration: BoxDecoration(
                        color: hover ? c.ink(0.06) : null, borderRadius: BorderRadius.circular(4)),
                    alignment: Alignment.center,
                    child: Text('←', style: ClippyText.sans(16, color: c.fg)),
                  ),
                ),
                const SizedBox(width: 8),
                Text('Settings', style: ClippyText.sans(14, weight: FontWeight.w600, color: c.fg)),
                Expanded(
                  child: Text('Esc to go back to clips',
                      textAlign: TextAlign.right,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ClippyText.sans(12, color: c.ink(c.t3))),
                ),
              ]),
            ),
            Expanded(
              child: widget.vertical
                  ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                        child: Wrap(spacing: 4, runSpacing: 4, children: nav),
                      ),
                      Container(height: 1, color: c.ink(c.hl)),
                      Expanded(child: section),
                    ])
                  : Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      SizedBox(
                        width: 200,
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(10, 12, 10, 12),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            for (final (i, n) in nav.indexed) ...[if (i > 0) const SizedBox(height: 2), n],
                          ]),
                        ),
                      ),
                      Container(width: 1, color: c.ink(c.hl)),
                      Expanded(child: section),
                    ]),
            ),
          ]),
        );
      },
    );
  }
}

/// The next layout for `L` (Call 14): Cards, Mosaic, Sectioned, Spotlight.
String nextLayout(String layout) {
  const order = ['cards', 'mosaic', 'sectioned', 'spotlight'];
  final i = order.indexOf(layout);
  return order[(i + 1) % order.length];
}

/// A section in the nav: the selected one inverts, like v2's list rows.
class SettingsNavItem extends StatelessWidget {
  const SettingsNavItem({super.key, required this.title, required this.selected, required this.onTap});
  final String title;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    return Pressable(
      onPressed: onTap,
      builder: (context, hover) => Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        alignment: Alignment.centerLeft,
        decoration: BoxDecoration(
          color: selected ? c.stage : hover ? c.ink(0.06) : null,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(title,
            maxLines: 1,
            style: ClippyText.sans(13,
                weight: selected ? FontWeight.w500 : FontWeight.w400, color: selected ? c.stagefg : c.ink(c.t2))),
      ),
    );
  }
}

/// A group of label–control rows: a 12 px title over 32 h rows (Call 1).
class SettingsGroup extends StatelessWidget {
  const SettingsGroup({super.key, required this.title, required this.rows, this.width = 340});
  final String title;
  final List<Widget> rows;
  final double width;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    // As wide as asked, or as the panel allows (the column is 420).
    return LayoutBuilder(
      builder: (context, box) => SizedBox(
        width: box.maxWidth.isFinite && box.maxWidth < width ? box.maxWidth : width,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(height: 22, child: Text(title, style: ClippyText.sans(12, color: c.ink(c.t3)))),
          ...rows,
        ]),
      ),
    );
  }
}

/// Groups side by side, wrapping when the panel is narrow.
class SettingsGroups extends StatelessWidget {
  const SettingsGroups(this.groups, {super.key});
  final List<Widget> groups;

  @override
  Widget build(BuildContext context) => Wrap(spacing: 40, runSpacing: 16, children: groups);
}

/// A label and its control; a note or a warning under it.
class SettingsRow extends StatelessWidget {
  const SettingsRow({super.key, required this.label, required this.control, this.note, this.warn = false});
  final String label;
  final Widget control;
  final String? note;
  final bool warn;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(
        height: 32,
        child: LayoutBuilder(
          builder: (context, box) => Row(children: [
            Expanded(
              child: Text(label,
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: ClippyText.sans(13, color: c.ink(c.t2))),
            ),
            const SizedBox(width: 12),
            // Its natural width, leaving the label 120; only a control wider
            // than that scales down rather than overflow.
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: (box.maxWidth - 132).clamp(0, double.infinity)),
              child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerRight, child: control),
            ),
          ]),
        ),
      ),
      if (note case final n?)
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(n, style: ClippyText.sans(12, color: warn ? c.warnt : c.ink(c.t3))),
        ),
    ]);
  }
}
