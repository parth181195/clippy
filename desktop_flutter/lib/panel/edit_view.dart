import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/clip.dart';
import '../data/clippy_db.dart';
import '../ui/primitives.dart';
import '../ui/tokens.dart';
import 'cards/clip_card.dart' show AppTile;
import 'clip_meta.dart';
import 'panel_model.dart';

class _SaveIntent extends Intent {
  const _SaveIntent({required this.paste});
  final bool paste;
}

class _CancelIntent extends Intent {
  const _CancelIntent();
}

/// Edit before paste (design extract §3.9, P05). Saving makes an edited copy;
/// the original stays in history. The draft lives in the model, so it
/// survives the panel hiding (plan 2a Call 17).
class EditView extends StatefulWidget {
  const EditView({super.key, required this.model, required this.db, required this.pasteNew, this.vertical = false});

  final PanelModel model;
  final ClippyDb db;

  /// Docked: the counts get their own line above the buttons (plan 8 Call 5).
  final bool vertical;

  /// Save & paste pastes the new copy, not the original (Call 12, P05-05).
  final void Function(int id) pasteNew;

  @override
  State<EditView> createState() => _EditViewState();
}

class _EditViewState extends State<EditView> {
  final _text = TextEditingController();
  final _focus = FocusNode(debugLabel: 'editor');
  late final int _id = widget.model.editingId!;
  late final ClipSummary? _clip = widget.db.summaryOf(_id);
  bool _loaded = false;
  Timer? _loading;

  PanelModel get m => widget.model;

  @override
  void initState() {
    super.initState();
    final draft = m.editDraft;
    if (draft != null) {
      _set(draft);
      _loaded = true;
    } else {
      // The preview first, then the whole content (P05-02).
      _set(_clip?.preview ?? '');
      _loading = Timer(Duration.zero, _load);
    }
    // The search field had focus; the editor takes it while it's open.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  void _load() {
    if (!mounted) return;
    final c = widget.db.contentFor(_id);
    setState(() {
      if (c != null) _set(utf8.decode(c.content, allowMalformed: true));
      _loaded = true;
    });
  }

  void _set(String s) => _text.value = TextEditingValue(text: s, selection: TextSelection.collapsed(offset: s.length));

  @override
  void dispose() {
    _loading?.cancel();
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _save({required bool paste}) {
    if (!_loaded) return;
    final c = _clip;
    final r = widget.db.saveEdited(_id, _text.text,
        nowMs: m.now().millisecondsSinceEpoch, fallback: c == null ? null : (type: c.type, mime: c.mime));
    m.endEdit();
    m.refresh();
    m.select(r.id);
    if (paste) widget.pasteNew(r.id);
  }

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    final clip = _clip;
    final mono = clip?.type == ContentType.code || clip?.type == ContentType.link;
    final value = _text.text;
    final lines = '\n'.allMatches(value).length + 1;
    final style = mono ? ClippyText.mono(14, height: 22, color: c.fg) : ClippyText.sans(14, height: 22, color: c.fg);
    final mark = clip?.sourceDeviceName == null ? appMark(clip?.sourceApp) : null;
    final editor = Container(
      constraints: const BoxConstraints(maxWidth: 960),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: c.ink(0.04),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: c.sel),
      ),
      child: TextField(
        controller: _text,
        focusNode: _focus,
        autofocus: true,
        style: style,
        cursorColor: c.ring,
        // Sized to the content (S5): one line to start, and Enter always adds
        // a line (final review I2); it scrolls once it outgrows the panel.
        minLines: 1,
        maxLines: null,
        keyboardType: TextInputType.multiline,
        onTapOutside: (_) {},
        decoration: const InputDecoration.collapsed(hintText: null),
        onChanged: m.setDraft,
      ),
    );
    final counts = Text('$lines ${lines == 1 ? 'line' : 'lines'} · ${value.characters.length} characters',
        style: ClippyText.sans(12, tabular: true, color: c.ink(c.t3)));
    final buttons = [
      const Spacer(),
      TextBtn('Cancel', keys: 'Esc', onPressed: m.endEdit),
      const SizedBox(width: 4),
      TextBtn('Save', keys: 'Ctrl S', onPressed: _loaded ? () => _save(paste: false) : null),
      const SizedBox(width: 8),
      PrimaryBtn(_loaded ? 'Save & paste' : 'Loading…',
          keys: 'Ctrl ↵', onPressed: _loaded ? () => _save(paste: true) : null),
    ];
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.keyS, control: true, includeRepeats: false): _SaveIntent(paste: false),
        SingleActivator(LogicalKeyboardKey.enter, control: true, includeRepeats: false): _SaveIntent(paste: true),
        SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false): _CancelIntent(),
      },
      child: Actions(
        actions: {
          _SaveIntent: CallbackAction<_SaveIntent>(onInvoke: (i) => _save(paste: i.paste)),
          _CancelIntent: CallbackAction<_CancelIntent>(onInvoke: (_) => m.endEdit()),
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              if (mark != null) ...[AppTile(mark: mark, size: 14), const SizedBox(width: 8)],
              Flexible(
                child: Text(
                  "${clip == null ? '' : relativeTime(clip.createdAt, m.now())} · "
                  "you're editing a copy, and the original stays in history",
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: ClippyText.sans(12, color: c.ink(c.t3)),
                ),
              ),
            ]),
            const SizedBox(height: 12),
            Flexible(child: editor),
            const SizedBox(height: 12),
            if (widget.vertical) ...[counts, const SizedBox(height: 8), Row(children: buttons)]
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 960),
                child: Row(children: [counts, ...buttons]),
              ),
          ]),
        ),
      ),
    );
  }
}
