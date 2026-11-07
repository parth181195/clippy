import 'package:flutter/material.dart';

import '../ui/primitives.dart';
import 'controls.dart';
import 'sections.dart';
import 'settings_view.dart';

/// Settings → General: on copy (sound, notifications; P10-04), links, the
/// phone, incognito, history size and Clear history, then launch at login
/// and crash reports (P14-01, P14-06).
class GeneralSection extends StatefulWidget {
  const GeneralSection({super.key, required this.deps});
  final SettingsDeps deps;

  @override
  State<GeneralSection> createState() => _GeneralSectionState();
}

class _GeneralSectionState extends State<GeneralSection> {
  /// Clear history asks first, inline (plan 2b Call 12).
  int? _asking;

  SettingsDeps get d => widget.deps;

  void _clear() {
    final n = d.db.clearHistory();
    setState(() => _asking = null);
    d.model.refresh();
    d.model.showToast('Cleared ${groupDigits(n)} ${n == 1 ? 'clip' : 'clips'}');
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: d.store,
        builder: (context, _) {
          final s = d.store.value;
          final asking = _asking;
          return SettingsGroups([
            SettingsGroup(title: 'On copy', rows: [
              SettingsRow(
                label: 'Sound on copy',
                control: SettingsToggle(
                  key: const ValueKey('toggle-sound'),
                  value: s.soundOnCopy,
                  onChanged: (v) => d.store.update((x) => x.copyWith(soundOnCopy: v)),
                ),
              ),
              SettingsRow(
                label: 'Notifications on copy',
                control: SettingsToggle(
                  key: const ValueKey('toggle-notifications'),
                  value: s.notificationsOnCopy,
                  onChanged: (v) => d.store.update((x) => x.copyWith(notificationsOnCopy: v)),
                ),
              ),
            ]),
            SettingsGroup(title: 'Links', rows: [
              SettingsRow(
                label: 'Link previews',
                note: 'Fetches page titles and icons, so it contacts those sites',
                control: SettingsToggle(
                  key: const ValueKey('toggle-previews'),
                  value: s.linkPreviewsEnabled,
                  onChanged: (v) => d.store.update((x) => x.copyWith(linkPreviewsEnabled: v)),
                ),
              ),
            ]),
            if (d.sync != null)
              SettingsGroup(title: 'Phone', rows: [
                SettingsRow(
                  label: 'Auto-sync to phone',
                  note: 'Text, links, code, colours and emoji up to 4 KB. Hidden clips never sync.',
                  control: SettingsToggle(
                    key: const ValueKey('toggle-sync-out'),
                    value: s.autoSyncOutgoing,
                    onChanged: (v) => d.store.update((x) => x.copyWith(autoSyncOutgoing: v)),
                  ),
                ),
                SettingsRow(
                  label: 'Accept clips from phone',
                  control: SettingsToggle(
                    key: const ValueKey('toggle-sync-in'),
                    value: s.autoSyncIncoming,
                    onChanged: (v) => d.store.update((x) => x.copyWith(autoSyncIncoming: v)),
                  ),
                ),
              ]),
            SettingsGroup(title: 'Incognito', width: 400, rows: [
              SettingsRow(
                label: 'Resumes after',
                note: 'Capture turns itself back on',
                control: SettingsSegmented<int>(
                  options: const [(60, '1 min'), (300, '5 min'), (900, '15 min'), (1800, '30 min'), (3600, '1 h')],
                  value: s.incognitoAutoDisableSecs,
                  onChanged: (v) => d.store.update((x) => x.copyWith(incognitoAutoDisableSecs: v)),
                ),
              ),
            ]),
            SettingsGroup(title: 'History', rows: [
              SettingsRow(
                label: 'History size',
                note: 'Older clips roll off. Pinned and favourites stay.',
                control: SettingsStepper(
                  value: s.historySize,
                  steps: historySteps,
                  onChanged: (v) => d.store.update((x) => x.copyWith(historySize: v)),
                ),
              ),
              if (asking == null)
                SettingsRow(
                  label: 'Clear history',
                  control: TextBtn('Clear…', onPressed: () {
                    final n = d.db.clearableCount();
                    if (n > 0) setState(() => _asking = n);
                  }),
                )
              else
                SettingsRow(
                  label: 'Clear history',
                  warn: true,
                  note: 'Clear ${groupDigits(asking)} ${asking == 1 ? 'clip' : 'clips'}? Pinned and favourites stay.',
                  control: Row(mainAxisSize: MainAxisSize.min, children: [
                    TextBtn('Cancel', onPressed: () => setState(() => _asking = null)),
                    const SizedBox(width: 4),
                    PrimaryBtn('Clear', onPressed: _clear),
                  ]),
                ),
            ]),
            SettingsGroup(title: 'App', rows: [
              SettingsRow(
                label: 'Launch at login',
                note: 'Starts Clippy hidden with your session',
                control: SettingsToggle(
                  key: const ValueKey('toggle-autostart'),
                  value: s.autostart,
                  onChanged: (v) => d.store.update((x) => x.copyWith(autostart: v)),
                ),
              ),
              SettingsRow(
                label: 'Crash reports',
                note: 'Error reports to Sentry, to help fix bugs. Never what you copied.',
                control: SettingsToggle(
                  key: const ValueKey('toggle-crash-reports'),
                  value: s.errorReporting,
                  onChanged: (v) => d.store.update((x) => x.copyWith(errorReporting: v)),
                ),
              ),
            ]),
          ]);
        },
      );
}
