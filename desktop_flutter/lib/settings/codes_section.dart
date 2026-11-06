import 'package:flutter/material.dart';

import '../panel/panel_model.dart';
import '../ui/primitives.dart';
import '../ui/tokens.dart';
import 'controls.dart';
import 'sections.dart';
import 'settings_view.dart';

/// Settings → Two-factor codes (P09-38): the counts, Manage / Import / Add
/// (each comes back here on Esc, P09-37), and the three switches.
class CodesSection extends StatelessWidget {
  const CodesSection({super.key, required this.deps});
  final SettingsDeps deps;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    final codes = deps.codes!;
    final m = deps.model;
    final store = deps.store;
    void open(PanelScreen s) => m.openCodesScreen(s, fromSettings: true);
    return ListenableBuilder(
      listenable: Listenable.merge([store, codes]),
      builder: (context, _) {
        final list = codes.list();
        final pinned = list.where((e) => e.pinned).length;
        final keyring = codes.storage.available;
        final s = store.value;
        return SettingsGroups([
          SettingsGroup(title: 'Your codes', width: 420, rows: [
            Text(
                [
                  '${list.length} ${list.length == 1 ? 'code' : 'codes'}',
                  if (pinned > 0) '$pinned pinned',
                ].join(' · '),
                style: ClippyText.sans(13, tabular: true, color: c.fg)),
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, children: [
              TextBtn('Manage list →', onPressed: list.isEmpty ? null : () => open(PanelScreen.codesManage)),
              TextBtn('Import file…', onPressed: keyring ? () => open(PanelScreen.codesImport) : null),
              TextBtn('Add code…', onPressed: keyring ? () => open(PanelScreen.codesAdd) : null),
            ]),
            if (!keyring) ...[
              const SizedBox(height: 6),
              Text('No system keyring — codes can’t be stored.', style: ClippyText.sans(12, color: c.warnt)),
            ],
          ]),
          SettingsGroup(title: 'Copying a code', width: 420, rows: [
            SettingsRow(
              label: 'Clear the clipboard 30 s after copying a code',
              control: SettingsToggle(
                key: const ValueKey('toggle-clear-clipboard'),
                value: s.codesClearClipboard,
                onChanged: (v) => store.update((x) => x.copyWith(codesClearClipboard: v)),
              ),
            ),
            SettingsRow(
              label: 'Hide codes until selected',
              control: SettingsToggle(
                key: const ValueKey('toggle-mask-codes'),
                value: s.codesMask,
                onChanged: (v) => store.update((x) => x.copyWith(codesMask: v)),
              ),
            ),
            SettingsRow(
              label: 'Open codes shortcut',
              note: 'Set in Shortcuts.',
              control: Text(s.hotkeyCodes.isEmpty ? 'not set' : s.hotkeyCodes.split('+').join(' '),
                  key: const ValueKey('codes-chord'), style: ClippyText.sans(13, color: c.ink(c.t2))),
            ),
            SettingsRow(
              label: 'Show the next code in the last 5 s',
              control: SettingsToggle(
                key: const ValueKey('toggle-next-code'),
                value: s.codesShowNext,
                onChanged: (v) => store.update((x) => x.copyWith(codesShowNext: v)),
              ),
            ),
          ]),
        ]);
      },
    );
  }
}
