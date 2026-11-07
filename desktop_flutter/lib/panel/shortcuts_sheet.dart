import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ui/tokens.dart';
import 'empty_state.dart' show chordText;
import 'panel_model.dart';

/// The shortcuts sheet, `?` (design extract §3.11, P14-08): Panel v2's six
/// groups, with each later milestone's keys added when they land, and the
/// global chords from settings under "Everything else".
class ShortcutsSheet extends StatefulWidget {
  const ShortcutsSheet({
    super.key,
    required this.model,
    required this.panelChord,
    required this.pasteLastChord,
    this.screenshotChord = '',
  });

  final PanelModel model;
  final String panelChord;
  final String pasteLastChord;

  /// Take a screenshot's chord (M6): listed only when set.
  final String screenshotChord;

  @override
  State<ShortcutsSheet> createState() => _ShortcutsSheetState();
}

class _ShortcutsSheetState extends State<ShortcutsSheet> {
  // The sheet holds focus while it's up, so keys don't reach the hidden
  // panel: only Esc and ? act, and they close it (plan 2a deferred minor).
  final _focus = FocusNode(debugLabel: 'sheet');

  PanelModel get model => widget.model;
  String get panelChord => widget.panelChord;
  String get pasteLastChord => widget.pasteLastChord;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is KeyDownEvent &&
        (e.logicalKey == LogicalKeyboardKey.escape || e.character == '?')) {
      model.closeOverlay();
    }
    return KeyEventResult.handled;
  }

  List<(String, List<(String, String)>)> get _groups => [
    (
      'Find',
      const [
        ('Search', 'Just type'),
        ('Filter by type', 'Ctrl P'),
        ('Remove last filter', 'Backspace'),
        ('All / Favourites', 'Alt'),
        ('Clear, then close', 'Esc'),
      ],
    ),
    (
      'Move and pick',
      const [
        ('Move', '← → ↑ ↓'),
        ('Pick 1–9', 'Ctrl 1–9'),
        ('Select several', 'Ctrl click'),
        ('Extend selection', 'Shift ← →'),
      ],
    ),
    (
      'Paste',
      const [
        ('Paste', '↵'),
        ('Paste as plain text', 'Shift ↵'),
        ('Copy only', 'Ctrl ↵'),
        ('Merge selected', 'Ctrl M'),
      ],
    ),
    (
      'Clip',
      const [
        ('Favourite', 'Ctrl S'),
        ('Pin to front', 'Ctrl Shift P'),
        ('Edit', 'Ctrl E'),
        ('Delete', 'Del'),
      ],
    ),
    ('Phone and codes', const [('Open link', 'Ctrl O'), ('Send to phone', 'Ctrl Shift S'), ('Pair a phone', 'Ctrl K')]),
    (
      'Everything else',
      [
        ('All actions', 'Ctrl K'),
        ('This sheet', '?'),
        if (panelChord.isNotEmpty) ('Open Clippy', chordText(panelChord)),
        if (pasteLastChord.isNotEmpty)
          ('Paste last', chordText(pasteLastChord)),
        if (widget.screenshotChord.isNotEmpty) ('Take screenshot', chordText(widget.screenshotChord)),
      ],
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    return Focus(
      focusNode: _focus,
      onKeyEvent: _onKey,
      child: GestureDetector(
        onTap: model.closeOverlay,
        child: Container(
          color: c.pop,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    'Keyboard shortcuts',
                    style: ClippyText.sans(
                      18,
                      weight: FontWeight.w600,
                      color: c.fg,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Text(
                    'Typing always searches. Every other action uses a chord.',
                    style: ClippyText.sans(12, color: c.ink(c.t3)),
                  ),
                  const Spacer(),
                  Text(
                    'Esc to close',
                    style: ClippyText.sans(12, color: c.ink(c.t3)),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final (i, (head, rows)) in _groups.indexed) ...[
                      if (i > 0) const SizedBox(width: 32),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              height: 24,
                              child: Text(
                                head,
                                style: ClippyText.sans(12, color: c.ink(c.t3)),
                              ),
                            ),
                            for (final (label, key) in rows)
                              Container(
                                height: 26,
                                decoration: BoxDecoration(
                                  border: Border(
                                    bottom: BorderSide(color: c.ink(0.08)),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: ClippyText.sans(
                                          13,
                                          color: c.ink(c.t2),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Text(
                                      key,
                                      style: ClippyText.sans(13, color: c.fg),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
