import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../panel/panel_model.dart';
import '../ui/glyphs.dart';
import '../ui/primitives.dart';
import '../ui/tokens.dart';
import 'code_card.dart' show issuerColour;
import 'codes_controller.dart';
import 'codes_service.dart';
import 'otp.dart';

/// Manage codes (P09-35, P09-36): rename (F2), pin (Ctrl Shift P), reorder
/// (Alt+↑/↓), delete (Del, then Del or Enter). The list re-reads the store
/// after every change (P09-39).
class ManageView extends StatefulWidget {
  const ManageView({super.key, required this.controller, this.vertical = false});
  final CodesController controller;

  /// Docked: the list fills the column, its commands wrapped above it (plan 8
  /// Call 5).
  final bool vertical;

  @override
  State<ManageView> createState() => _ManageViewState();
}

class _ManageViewState extends State<ManageView> {
  final _focus = FocusNode(debugLabel: 'manage');
  final _renameNode = FocusNode(debugLabel: 'manage-rename');
  final _renameText = TextEditingController();
  final _scroll = ScrollController();
  static const _rowHeight = 36.0;
  int? _selected, _renaming, _confirming;
  bool _blocked = false;

  CodesController get k => widget.controller;
  CodesService get codes => k.codes;
  PanelModel get m => k.model;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_keepFocus);
    // Leaving the field saves, unless Esc already dropped the rename.
    _renameNode.addListener(() {
      if (!_renameNode.hasFocus && _renaming != null) _saveRename();
    });
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_keepFocus);
    _renaming = null;
    _renameNode.dispose();
    _renameText.dispose();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _keepFocus() {
    final p = FocusManager.instance.primaryFocus;
    if (p == _focus || p == _renameNode) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final now = FocusManager.instance.primaryFocus;
      if (mounted && now != _focus && now != _renameNode) _focus.requestFocus();
    });
  }

  List<CodeEntry> get _list => codes.list();

  int _index(List<CodeEntry> l) {
    final i = l.indexWhere((e) => e.id == _selected);
    return i < 0 ? 0 : i;
  }

  void _select(List<CodeEntry> l, int i) {
    if (l.isEmpty) return;
    setState(() {
      _selected = l[i.clamp(0, l.length - 1)].id;
      _confirming = null;
    });
    _reveal(i.clamp(0, l.length - 1));
  }

  void _reveal(int i) {
    if (!_scroll.hasClients) return;
    final p = _scroll.position;
    final top = i * _rowHeight, bottom = top + _rowHeight;
    var to = p.pixels;
    if (top < to) {
      to = top;
    } else if (bottom > to + p.viewportDimension) {
      to = bottom - p.viewportDimension;
    }
    if (to != p.pixels) _scroll.jumpTo(to.clamp(0, p.maxScrollExtent));
  }

  void _startRename(CodeEntry e) {
    _renameText.text = e.issuer;
    _renameText.selection = TextSelection(baseOffset: 0, extentOffset: e.issuer.length);
    setState(() {
      _renaming = e.id;
      _confirming = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _renameNode.requestFocus();
    });
  }

  void _saveRename() {
    final id = _renaming;
    if (id == null) return;
    _renaming = null;
    codes.rename(id, _renameText.text);
    if (mounted) {
      setState(() {});
      _focus.requestFocus();
    }
  }

  void _abortRename() {
    setState(() => _renaming = null);
    _focus.requestFocus();
  }

  /// Swaps with the neighbour in the same group: pinned codes stay first.
  void _move(List<CodeEntry> l, int by) {
    final i = _index(l), j = i + by;
    if (l.isEmpty || j < 0 || j >= l.length || l[j].pinned != l[i].pinned) return;
    final ids = [for (final e in l) e.id];
    ids[i] = l[j].id;
    ids[j] = l[i].id;
    _selected = l[i].id; // the moved code stays selected
    codes.reorder(ids);
    _reveal(j);
  }

  void _delete(CodeEntry e, List<CodeEntry> l) {
    final i = _index(l);
    codes.delete(e.id);
    final rest = _list;
    setState(() {
      _confirming = null;
      _selected = rest.isEmpty ? null : rest[i.clamp(0, rest.length - 1)].id;
    });
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    final key = e.logicalKey;
    // Only the arrows repeat: a held Del alternated ask and delete, and
    // wiped one code after another (final review, M4, C2).
    final arrow = key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown;
    if (e is! KeyDownEvent && !(e is KeyRepeatEvent && arrow)) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    if (key == LogicalKeyboardKey.escape) {
      if (_renaming != null) {
        _abortRename();
      } else if (_confirming != null || _blocked) {
        setState(() {
          _confirming = null;
          _blocked = false;
        });
      } else {
        m.closeCodesScreen();
      }
      return KeyEventResult.handled;
    }
    // Every other key belongs to the rename field while it's open.
    if (FocusManager.instance.primaryFocus != _focus) return KeyEventResult.ignored;
    if (keys.isControlPressed && keys.isShiftPressed) {
      if (key == LogicalKeyboardKey.keyA) {
        _open(PanelScreen.codesAdd);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyO) {
        _open(PanelScreen.codesImport);
        return KeyEventResult.handled;
      }
    }
    final l = _list;
    if (l.isEmpty) return KeyEventResult.ignored;
    final i = _index(l);
    final sel = l[i];
    if (_confirming != null) {
      if (key == LogicalKeyboardKey.delete || key == LogicalKeyboardKey.enter) {
        _delete(sel, l);
      } else {
        setState(() => _confirming = null);
      }
      return KeyEventResult.handled;
    }
    final up = key == LogicalKeyboardKey.arrowUp, down = key == LogicalKeyboardKey.arrowDown;
    if ((up || down) && keys.isAltPressed) {
      _move(l, up ? -1 : 1);
    } else if (up || down) {
      _select(l, i + (up ? -1 : 1));
    } else if (key == LogicalKeyboardKey.f2) {
      _startRename(sel);
    } else if (key == LogicalKeyboardKey.delete) {
      // Without a key every card reads as broken; good codes mustn't be
      // deleted for it (final review, M4, I4).
      setState(() => codes.storage.available ? _confirming = sel.id : _blocked = true);
    } else if (key == LogicalKeyboardKey.keyP && keys.isControlPressed && keys.isShiftPressed) {
      codes.setPinned(sel.id, !sel.pinned);

    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  /// Add and Import from the Manage header (P09-26, P09-36: their keys work
  /// here); opened from Settings, they still go back there.
  void _open(PanelScreen s) => m.openCodesScreen(s, fromSettings: m.codesFromSettings);

  static String kindLabel(CodeEntry e) => switch (e.kind) {
        OtpKind.totp => 'TOTP · ${e.period}s',
        OtpKind.hotp => 'HOTP',
        OtpKind.steam => 'Steam',
      };

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: ListenableBuilder(
        listenable: codes,
        builder: (context, _) {
          final l = _list;
          final i = _index(l);
          final confirming = l.where((e) => e.id == _confirming).firstOrNull;
          final banner = _blocked
              ? '${codes.keyringProblem} Codes can’t be deleted until then.'
              : confirming == null
                  ? null
                  : 'Delete ${confirming.issuer}? Press Del or Enter again.';
          final title = Text('Manage codes',
              maxLines: 1, overflow: TextOverflow.ellipsis,
              style: ClippyText.sans(14, weight: FontWeight.w600, color: c.fg));
          final count = Text('${l.length} ${l.length == 1 ? 'code' : 'codes'}',
              style: ClippyText.sans(12, tabular: true, color: c.ink(c.t3)));
          // Add and Import are buttons; the rest say which key does what.
          final commands = <(String, String, VoidCallback?)>[
            ('Add', 'Ctrl Shift A', () => _open(PanelScreen.codesAdd)),
            ('Import', 'Ctrl Shift O', () => _open(PanelScreen.codesImport)),
            ('Rename', 'F2', null),
            ('Pin', 'Ctrl Shift P', null),
            ('Move', 'Alt ↑↓', null),
            ('Delete', 'Del', null),
            ('Back', 'Esc', null),
          ];
          final list = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (banner != null)
              Container(
                height: 34,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                alignment: Alignment.centerLeft,
                color: c.ink(0.06),
                child: Text(banner,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: ClippyText.sans(13, color: c.warnt)),
              ),
            Expanded(
              child: l.isEmpty
                  ? Center(child: Text('No codes', style: ClippyText.sans(13, color: c.ink(c.t3))))
                  : ListView.builder(
                      controller: _scroll,
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      itemExtent: _rowHeight,
                      itemCount: l.length,
                      itemBuilder: (context, n) => _row(c, l[n], n == i),
                    ),
            ),
          ]);
          if (widget.vertical) {
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Container(
                padding: const EdgeInsets.fromLTRB(16, 12, 12, 10),
                decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.ink(c.hl)))),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                    Flexible(child: title),
                    const SizedBox(width: 10),
                    count,
                  ]),
                  const SizedBox(height: 8),
                  Wrap(spacing: 6, runSpacing: 2, children: [
                    for (final (label, keys, tap) in commands)
                      Pressable(
                        onPressed: tap ?? () {},
                        builder: (context, hover) => Container(
                          height: 22,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          decoration: BoxDecoration(
                              color: hover && tap != null ? c.ink(0.06) : null, borderRadius: BorderRadius.circular(4)),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            Text(label,
                                style: ClippyText.sans(12,
                                    weight: tap != null ? FontWeight.w500 : FontWeight.w400,
                                    color: tap != null ? c.fg : c.ink(c.t2))),
                            const SizedBox(width: 6),
                            Text(keys, style: ClippyText.sans(11, color: c.ink(c.t3))),
                          ]),
                        ),
                      ),
                  ]),
                ]),
              ),
              Expanded(child: list),
            ]);
          }
          return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Container(
              width: 220,
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 12),
              decoration: BoxDecoration(border: Border(right: BorderSide(color: c.ink(c.hl)))),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                title,
                const SizedBox(height: 4),
                count,
                const SizedBox(height: 12),
                for (final (label, keys, tap) in commands)
                  Pressable(
                    onPressed: tap ?? () {},
                    builder: (context, hover) => Container(
                      height: 24,
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      decoration: BoxDecoration(
                          color: hover && tap != null ? c.ink(0.06) : null, borderRadius: BorderRadius.circular(4)),
                      child: Row(children: [
                        Expanded(
                          child: Text(label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: ClippyText.sans(12,
                                  weight: tap != null ? FontWeight.w500 : FontWeight.w400,
                                  color: tap != null ? c.fg : c.ink(c.t2))),
                        ),
                        Flexible(
                          child: Text(keys,
                              maxLines: 1, overflow: TextOverflow.ellipsis, style: ClippyText.sans(11, color: c.ink(c.t3))),
                        ),
                      ]),
                    ),
                  ),
              ]),
            ),
            Expanded(child: list),
          ]);
        },
      ),
    );
  }

  Widget _row(ClippyColors c, CodeEntry e, bool selected) {
    final renaming = _renaming == e.id;
    final soft = c.ink(c.t3);
    return GestureDetector(
      key: ValueKey('manage-row-${e.id}'),
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() {
        _selected = e.id;
        _confirming = null;
      }),
      onDoubleTap: () => _startRename(e),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 8),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: selected ? c.sel : null,
          borderRadius: BorderRadius.circular(4),
        ),
        child: Row(children: [
          Container(
            width: 20,
            height: 20,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: issuerColour(e.issuer), borderRadius: BorderRadius.circular(4)),
            child: Text(e.issuer.isEmpty ? '?' : e.issuer.characters.first.toUpperCase(),
                style: ClippyText.sans(11, weight: FontWeight.w600, color: const Color(0xFFFFFFFF))),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: renaming
                ? Container(
                    height: 26,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    alignment: Alignment.centerLeft,
                    decoration: BoxDecoration(
                      color: c.ink(0.06),
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: c.ring),
                    ),
                    child: TextField(
                      controller: _renameText,
                      focusNode: _renameNode,
                      style: ClippyText.sans(13, color: c.fg),
                      cursorColor: c.ring,
                      cursorWidth: 1.5,
                      onEditingComplete: () {},
                      onSubmitted: (_) => _saveRename(),
                      decoration: const InputDecoration.collapsed(hintText: 'Issuer'),
                    ),
                  )
                : Text.rich(
                    TextSpan(children: [
                      TextSpan(text: e.issuer, style: ClippyText.sans(13, weight: FontWeight.w500, color: c.fg)),
                      if (e.account.isNotEmpty) TextSpan(text: '  ${e.account}', style: ClippyText.sans(12, color: soft)),
                      if (e.tags.isNotEmpty) TextSpan(text: '  ${e.tags.join(' · ')}', style: ClippyText.sans(11, color: soft)),
                    ]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
          ),
          const SizedBox(width: 10),
          if (e.pinned) ...[GlyphIcon(Glyph.pin, size: 12, color: soft, filled: true), const SizedBox(width: 8)],
          SizedBox(
            width: 80,
            child: Text(kindLabel(e),
                textAlign: TextAlign.right, maxLines: 1, style: ClippyText.sans(11, tabular: true, color: soft)),
          ),
        ]),
      ),
    );
  }
}
