import 'package:flutter/material.dart';

import '../data/clip.dart';
import '../ui/glyphs.dart';
import '../ui/primitives.dart';
import '../ui/tokens.dart';
import 'controls.dart';
import 'sections.dart';

/// "tr a-z A-Z" → ("tr", ["a-z", "A-Z"]): actions run without a shell, the
/// clip last. v0.4.2 kept the whole line as the program's name, so a
/// command with arguments could never run.
(String, List<String>)? splitCommand(String line) {
  final parts = line.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
  if (parts.isEmpty) return null;
  return (parts.first, parts.sublist(1));
}

/// Settings → Actions (PX-14, plan 2b Call 13): a type's actions, the
/// built-in "Open in browser" marked and kept, Remove for the rest, and Add
/// (a name and a command) saved on Enter. The right-click menu reads them
/// from the database, so a change shows there at once.
class ActionsSection extends StatefulWidget {
  const ActionsSection({super.key, required this.deps});
  final SettingsDeps deps;

  @override
  State<ActionsSection> createState() => _ActionsSectionState();
}

class _ActionsSectionState extends State<ActionsSection> {
  static const _types = [
    (ContentType.text, 'Text'),
    (ContentType.link, 'Link'),
    (ContentType.code, 'Code'),
    (ContentType.color, 'Colour'),
    (ContentType.image, 'Image'),
    (ContentType.file, 'File'),
  ];

  ContentType _type = ContentType.link;
  bool _adding = false;
  String _name = '', _command = '';

  SettingsDeps get d => widget.deps;

  void _add() {
    final cmd = splitCommand(_command);
    if (cmd == null) return;
    final name = _name.trim().isEmpty ? _command.trim() : _name.trim();
    d.db.insertAction(type: _type, label: name, command: cmd.$1, args: cmd.$2);
    _form(false);
  }

  /// Opens or closes the form, always empty (final review: a cancelled
  /// form's command was saved by the next Add).
  void _form(bool open) => setState(() {
        _adding = open;
        _name = _command = '';
      });

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    final actions = d.db.actionsFor(_type);
    final typeName = _types.firstWhere((t) => t.$1 == _type).$2;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SettingsSegmented<ContentType>(
        options: _types,
        value: _type,
        onChanged: (t) {
          _type = t;
          _form(false);
        },
      ),
      const SizedBox(height: 10),
      ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (actions.isEmpty)
            SizedBox(
              height: 32,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('No actions for ${typeName.toLowerCase()} clips yet.',
                    style: ClippyText.sans(13, color: c.ink(c.t3))),
              ),
            ),
          for (final a in actions)
            SizedBox(
              height: 32,
              child: Row(children: [
                SizedBox(
                  width: 180,
                  child: Text(a.label,
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: ClippyText.sans(13, color: c.fg)),
                ),
                Expanded(
                  child: Text(
                    a.kind == 'open_url' ? 'xdg-open <url>' : [?a.command, ...a.args, '<clip>'].join(' '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ClippyText.mono(12, color: c.ink(c.t3)),
                  ),
                ),
                if (a.isDefault || a.kind == 'open_url')
                  Text('Built in', style: ClippyText.sans(12, color: c.ink(c.t3)))
                else
                  IconBtn(Glyph.x, key: const ValueKey('remove-action'), tooltip: 'Remove', size: 28, glyphSize: 14,
                      onPressed: () => setState(() => d.db.deleteAction(a.id))),
              ]),
            ),
          const SizedBox(height: 8),
          if (!_adding)
            TextBtn('Add', onPressed: () => _form(true))
          else ...[
            Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              SettingsTextInput(
                key: const ValueKey('action-name'),
                value: '',
                hint: 'Name',
                width: 160,
                autofocus: true,
                onSubmitted: (_) {},
                onChanged: (v) => _name = v,
                onEnter: _add,
              ),
              SettingsTextInput(
                key: const ValueKey('action-command'),
                value: '',
                hint: 'Command, e.g. code',
                width: 260,
                mono: true,
                onSubmitted: (_) {},
                onChanged: (v) => _command = v,
                onEnter: _add,
              ),
              PrimaryBtn('Add', keys: '↵', onPressed: _add),
              TextBtn('Cancel', onPressed: () => _form(false)),
            ]),
            const SizedBox(height: 6),
            Text('Runs without a shell, with the clip as the last argument.',
                style: ClippyText.sans(12, color: c.ink(c.t3))),
          ],
        ]),
      ),
    ]);
  }
}
