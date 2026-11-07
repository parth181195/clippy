import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../capture/secret.dart';
import '../data/clip.dart';
import '../data/clippy_db.dart';
import '../paste/paste_service.dart';
import '../ui/primitives.dart';
import '../ui/tokens.dart';
import 'clip_meta.dart';
import 'context_menu.dart';
import 'header.dart' show typeName;
import 'menu_parts.dart';
import 'panel_callbacks.dart';
import 'panel_model.dart';
import 'send_to_phone.dart';
import 'sync_caption.dart';

class _MoveIntent extends Intent {
  const _MoveIntent(this.delta);
  final int delta;
}

class _RunIntent extends Intent {
  const _RunIntent();
}

class _CloseIntent extends Intent {
  const _CloseIntent();
}

/// Ctrl+K, every action in one search (design extract §3.5 S3): the selected
/// clip's actions, its type's custom actions, and Clippy's own. Rows of later
/// milestones (send, pair, pick colour, screenshot) appear with them.
class PaletteView extends StatefulWidget {
  const PaletteView({super.key, required this.model, required this.db, required this.on, this.clipId});

  final PanelModel model;
  final ClippyDb db;
  final PanelCallbacks on;
  final int? clipId;

  @override
  State<PaletteView> createState() => _PaletteViewState();
}

class _PaletteViewState extends State<PaletteView> {
  final _query = TextEditingController();
  final _focus = FocusNode(debugLabel: 'palette');
  final _scroll = ScrollController();

  /// What the palette acts on: a link as domain and path, like the stage.
  String _context(ClipSummary c) {
    if (m.isMasked(c)) return 'a hidden clip';
    final u = c.type == ContentType.link ? splitUrl(c.preview) : null;
    return u != null ? '${u.domain}${u.path}' : c.preview.replaceAll('\n', ' ');
  }
  int _index = 0;

  PanelModel get m => widget.model;
  PanelCallbacks get on => widget.on;
  ClipSummary? get _clip => widget.clipId == null ? null : widget.db.summaryOf(widget.clipId!);
  final _selectedKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    // The search field had focus; the palette's own field takes it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _query.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  List<(String, List<ClipMenuItem>)> get _groups {
    final c = _clip;
    final groups = <(String, List<ClipMenuItem>)>[];
    if (c != null) {
      final copy = on.copyOnly;
      groups.add((
        'Clip',
        [
          ClipMenuItem('Paste', () => on.paste(c.id, PasteMode.normal), keys: '↵'),
          ClipMenuItem('Paste as plain text', () => on.paste(c.id, PasteMode.plainText),
              keys: 'Shift ↵',
              enabled: c.isTextShaped,
              note: c.isTextShaped ? null : '${typeName(c.type)}s have no plain text'),
          if (copy != null)
            ClipMenuItem('Copy only', () {
              copy(c.id);
              m.showToast('Copied');
            }, keys: 'Ctrl ↵'),
          ClipMenuItem('Paste with Ctrl+Shift+V', () => on.paste(c.id, PasteMode.shiftedChord)),
          if (on.send != null && !isMaskedClip(c)) ...[
            if ((on.phones?.call() ?? const []).length < 2)
              ClipMenuItem(sendLabel(on, c), () {
                m.closeOverlay();
                sendToPhone(m, on, c.id);
              }, keys: 'Ctrl Shift S')
            else
              for (final p in on.phones!())
                ClipMenuItem('Send to ${p.name}', () {
                  m.closeOverlay();
                  sendToPhone(m, on, c.id, deviceId: p.deviceId);
                }, note: p.connected ? 'connected' : 'offline · queue'),
          ],
          ...clipStateItems(m, c, edit: 'Edit before pasting'),
          ClipMenuItem('Delete', () => m.delete(c.id), keys: 'Del'),
        ],
      ));
      final typed = typeActionItems(m, on, widget.db, c);
      if (typed.isNotEmpty) groups.add(('This ${typeName(c.type).toLowerCase()}', typed));
    }
    final retryable = switch (on.caption?.call()) {
      CaptionFailure() || CaptionOffline(waiting: > 0) => true,
      _ => false,
    };
    groups.add(('Clippy', [
      if (on.takeScreenshot case final shot?)
        ClipMenuItem('Take screenshot', () {
          m.closeOverlay();
          shot();
        }, keys: on.screenshotKeys?.call() ?? ''),
      if (on.pickColour case final pick?)
        ClipMenuItem('Pick colour from screen', () {
          m.closeOverlay();
          pick();
        }),
      if (on.retrySync case final retry? when retryable)
        ClipMenuItem('Retry sending to ${_phoneName(on)}', () async {
          m.closeOverlay();
          final msg = await retry();
          if (msg != null) m.showToast(msg);
        }),
      for (final t in on.transferRows?.call() ?? const <({String id, String name, bool failed})>[])
        if (t.failed && on.retryTransfer != null)
          ClipMenuItem('Retry sending ${t.name}', () {
            m.closeOverlay();
            on.retryTransfer!(t.id);
          })
        else if (!t.failed && on.cancelTransfer != null)
          ClipMenuItem('Cancel sending ${t.name}', () {
            m.closeOverlay();
            on.cancelTransfer!(t.id);
          }),
      if (on.pair case final pair?)
        ClipMenuItem('Pair a phone…', () {
          m.closeOverlay();
          pair();
        }),
      ClipMenuItem('Keyboard shortcuts', () => m.openOverlay(const Sheet()), keys: '?'),
    ]));
    final q = _query.text.trim().toLowerCase();
    return [
      for (final (head, items) in groups)
        if (items.where((i) => q.isEmpty || i.label.toLowerCase().contains(q)).toList() case final kept
            when kept.isNotEmpty)
          (head, kept),
    ];
  }

  static String _phoneName(PanelCallbacks on) {
    final p = on.phones?.call() ?? const [];
    return p.length == 1 ? p.first.name : 'your phone';
  }

  List<ClipMenuItem> get _items => [for (final (_, items) in _groups) ...items];

  void _move(int d) {
    final n = _items.length;
    if (n == 0) return;
    setState(() => _index = (_index + d) % n);
    // Keyboard-first: the selected row stays in view (final review M8).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _selectedKey.currentContext;
      if (ctx != null) Scrollable.ensureVisible(ctx, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
      if (ctx != null) Scrollable.ensureVisible(ctx, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart);
    });
  }

  void _run([ClipMenuItem? item]) {
    final items = _items;
    final it = item ?? (items.isEmpty ? null : items[_index.clamp(0, items.length - 1)]);
    if (it == null || !it.enabled) return;
    m.closeOverlay();
    it.run();
  }

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    final sel = _clip;
    final rows = <Widget>[];
    var i = 0;
    for (final (head, items) in _groups) {
      rows.add(MenuGroupHead(head));
      for (final item in items) {
        final here = i++;
        rows.add(MenuRow(key: here == _index ? _selectedKey : null, label: item.label, keys: item.keys,
            note: item.note, enabled: item.enabled, selected: here == _index, outlined: true, onTap: () => _run(item)));
      }
    }
    return Stack(children: [
      Positioned.fill(
        child: GestureDetector(onTap: m.closeOverlay, child: const ColoredBox(color: Color(0x8C000000))),
      ),
      Positioned(
        top: 14,
        bottom: 14,
        left: 0,
        right: 0,
        child: Center(
          child: Shortcuts(
            shortcuts: const {
              SingleActivator(LogicalKeyboardKey.arrowDown): _MoveIntent(1),
              SingleActivator(LogicalKeyboardKey.arrowUp): _MoveIntent(-1),
              SingleActivator(LogicalKeyboardKey.enter, includeRepeats: false): _RunIntent(),
              SingleActivator(LogicalKeyboardKey.enter, shift: true, includeRepeats: false): _RunIntent(),
              SingleActivator(LogicalKeyboardKey.enter, control: true, includeRepeats: false): _RunIntent(),
              SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false): _CloseIntent(),
            },
            child: Actions(
              actions: {
                _MoveIntent: CallbackAction<_MoveIntent>(onInvoke: (i) => _move(i.delta)),
                _RunIntent: CallbackAction<_RunIntent>(onInvoke: (_) => _run()),
                _CloseIntent: CallbackAction<_CloseIntent>(onInvoke: (_) => m.closeOverlay()),
              },
              child: Popover(
                width: 600,
                padding: EdgeInsets.zero,
                child: Column(children: [
                  Container(
                    height: 44,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.ink(c.hl)))),
                    child: Row(children: [
                      Expanded(
                        child: TextField(
                          controller: _query,
                          focusNode: _focus,
                          style: ClippyText.sans(14, color: c.fg),
                          cursorColor: c.ring,
                          onChanged: (_) => setState(() => _index = 0),
                          onTapOutside: (_) {},
                          onEditingComplete: () {},
                          decoration: const InputDecoration.collapsed(hintText: null).copyWith(
                            hint: Padding(
                              padding: const EdgeInsets.only(left: 4),
                              child: Text('Search actions…', style: ClippyText.sans(14, color: c.ink(c.t3))),
                            ),
                          ),
                        ),
                      ),
                      if (sel != null)
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 260),
                          child: Text('for “${_context(sel)}”',
                              maxLines: 1, overflow: TextOverflow.ellipsis, style: ClippyText.sans(12, color: c.ink(c.t3))),
                        ),
                    ]),
                  ),
                  Expanded(
                    child: RawScrollbar(
                      controller: _scroll,
                      thumbVisibility: true,
                      thickness: 3,
                      radius: const Radius.circular(2),
                      thumbColor: c.ink(0.28),
                      mainAxisMargin: 8,
                      crossAxisMargin: 3,
                      child: ListView(
                          controller: _scroll,
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                          children: rows),
                    ),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    ]);
  }
}
