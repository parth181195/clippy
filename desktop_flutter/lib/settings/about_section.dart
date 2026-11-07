import 'package:flutter/material.dart';

import '../app/app_info.dart';
import '../app/update_check.dart';
import '../panel/clip_meta.dart' show bytesText;
import '../panel/sync_caption.dart' show agoText;
import '../ui/primitives.dart';
import '../ui/tokens.dart';
import 'controls.dart';
import 'sections.dart';
import 'settings_view.dart';

/// The status line under the version (P14-03), as v0.4.2 words it.
({String text, bool warn, String? url}) updateStatus(UpdateCheck? u, DateTime now) {
  if (u == null) return (text: 'Not checked yet', warn: false, url: null);
  if (u.checking) return (text: 'Checking…', warn: false, url: null);
  final l = u.last;
  if (l == null) return (text: 'Not checked yet', warn: false, url: null);
  if (!l.ok) return (text: 'Couldn’t check · ${l.error}', warn: true, url: null);
  if (l.newer) return (text: 'Clippy ${l.latest} is available →', warn: false, url: l.url ?? '$repoUrl/releases');
  return (text: 'Up to date · checked ${agoText(l.checkedAt, now)}', warn: false, url: null);
}

/// The phone app's row: its version, and the latest when it's behind.
String phoneAppText(AppInfo i, UpdateInfo? last) {
  final phone = i.phones.where((p) => p.appVersion != null).firstOrNull;
  if (phone == null) return i.phones.isEmpty ? 'not paired' : 'version not reported';
  final latest = last?.latest;
  return latest != null && latest != phone.appVersion ? '${phone.appVersion} → $latest available' : phone.appVersion!;
}

/// Settings → About (P14-12, plan 7 Call 6): v0.4.2's rows in v2's groups.
class AboutSection extends StatefulWidget {
  const AboutSection({super.key, required this.deps});
  final SettingsDeps deps;

  @override
  State<AboutSection> createState() => _AboutSectionState();
}

class _AboutSectionState extends State<AboutSection> {
  AppInfo? _info;
  SettingsDeps get d => widget.deps;

  @override
  void initState() {
    super.initState();
    d.appInfo?.call().then((i) {
      if (mounted) setState(() => _info = i);
    });
  }

  Widget _value(String text, {String? url}) {
    final c = ClippyColors.of(context);
    if (url != null) return TextBtn(text, onPressed: () => d.openUrl?.call(url));
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 220),
      child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: ClippyText.mono(12, color: c.fg)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final u = d.updates;
    return ListenableBuilder(
      listenable: Listenable.merge([d.store, ?u]),
      builder: (context, _) {
        final i = _info;
        final st = updateStatus(u, DateTime.now());
        final s = d.store.value;
        String or(String? v) => v == null || v.isEmpty ? '—' : v;
        return SettingsGroups([
          SettingsGroup(title: 'Clippy ${i?.version ?? ''}', width: 360, rows: [
            SettingsRow(
              label: 'Updates',
              warn: st.warn,
              note: st.url == null ? st.text : null,
              control: st.url != null
                  ? TextBtn(st.text, key: const ValueKey('about-newer'), onPressed: () => d.openUrl?.call(st.url!))
                  : TextBtn('Check now',
                      key: const ValueKey('about-check'), onPressed: u == null || u.checking ? null : () => u.check()),
            ),
            SettingsRow(
              label: 'Check daily',
              control: SettingsToggle(
                key: const ValueKey('toggle-check-daily'),
                value: s.autoUpdateCheck,
                onChanged: (v) => d.store.update((x) => x.copyWith(autoUpdateCheck: v)),
              ),
            ),
          ]),
          SettingsGroup(title: 'Build', rows: [
            SettingsRow(label: 'Commit', control: _value(or(i?.commit))),
            SettingsRow(label: 'Runtime', control: _value(or(i?.runtime))),
            SettingsRow(
                label: 'Shell ext',
                control: _value(i == null
                    ? '—'
                    : i.shellExtension == null
                        ? 'not installed'
                        : 'v${i.shellExtension}${i.gnome == null ? '' : ' · GNOME ${i.gnome}'}')),
            SettingsRow(label: 'Platform', control: _value(or(i?.platform))),
          ]),
          SettingsGroup(title: 'Data', rows: [
            SettingsRow(
                label: 'History',
                control: _value(i == null ? '—' : '${groupDigits(i.historyCount)} clips · ${bytesText(i.dbBytes)}')),
            SettingsRow(
                label: 'Codes',
                control: _value(
                    i == null ? '—' : '${i.codesCount} · ${i.codesBackend == 'gnome_libsecret' ? 'keyring' : i.codesBackend}')),
            SettingsRow(label: 'Location', control: _value(or(i?.dataDir))),
            SettingsRow(label: 'Phone app', control: _value(i == null ? '—' : phoneAppText(i, u?.last))),
          ]),
          SettingsGroup(title: 'Links', rows: [
            SettingsRow(label: 'Source', control: _value('github.com/parth181195/clippy', url: repoUrl)),
            SettingsRow(label: 'Changelog', control: _value('Release notes', url: '$repoUrl/releases')),
            SettingsRow(label: 'Issues', control: _value('Report a bug', url: '$repoUrl/issues/new')),
            SettingsRow(label: 'License', control: _value('GPL-3.0')),
          ]),
        ]);
      },
    );
  }
}
