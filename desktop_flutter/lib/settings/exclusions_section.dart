import 'package:flutter/material.dart';

import '../shell/password_apps.dart';
import '../ui/glyphs.dart';
import '../ui/primitives.dart';
import '../ui/tokens.dart';
import 'controls.dart';
import 'sections.dart';
import 'settings_view.dart';

/// Settings → Exclusions (P06-07, P06-08, P06-11): copies made while an
/// excluded app is focused are dropped. Installed password managers that
/// aren't excluded yet are offered as one-click chips.
class ExclusionsSection extends StatefulWidget {
  const ExclusionsSection({super.key, required this.deps, this.detect});
  final SettingsDeps deps;

  /// Finds installed password apps; [detectPasswordApps] by default.
  final List<PasswordApp> Function()? detect;

  @override
  State<ExclusionsSection> createState() => _ExclusionsSectionState();
}

class _ExclusionsSectionState extends State<ExclusionsSection> {
  late final List<PasswordApp> _installed = (widget.detect ?? detectPasswordApps)();
  String _draft = '';
  int _formKey = 0;

  SettingsDeps get d => widget.deps;

  void _add(String id) {
    d.db.addExcludedApp(id);
    setState(() {
      _draft = '';
      _formKey++; // a fresh, empty field
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    final apps = d.db.excludedApps();
    final have = apps.toSet();
    final offered = [for (final a in _installed) if (!have.contains(a.appId.toLowerCase())) a];
    Widget chip(String label, {Key? key, VoidCallback? onRemove, VoidCallback? onTap, bool mono = false}) => Pressable(
          key: key,
          onPressed: onTap ?? () {},
          builder: (context, hover) => Container(
            height: 26,
            padding: EdgeInsets.only(left: 10, right: onRemove == null ? 10 : 4),
            decoration: BoxDecoration(color: c.ink(hover && onTap != null ? 0.12 : 0.08), borderRadius: BorderRadius.circular(4)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (onTap != null) ...[Text('+', style: ClippyText.sans(13, color: c.ink(c.t2))), const SizedBox(width: 6)],
              Text(label, style: mono ? ClippyText.mono(12, color: c.fg) : ClippyText.sans(12, color: c.fg)),
              if (onRemove != null)
                IconBtn(Glyph.x, key: ValueKey('remove-$label'), tooltip: 'Remove', size: 22, glyphSize: 12,
                    onPressed: onRemove),
            ]),
          ),
        );
    return ListenableBuilder(
      listenable: d.store,
      builder: (context, _) => SettingsGroups([
        SettingsGroup(title: '${apps.length} ${apps.length == 1 ? 'app' : 'apps'} excluded', width: 520, rows: [
          const SizedBox(height: 4),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final a in apps)
              chip(a, mono: true, onRemove: () => setState(() => d.db.removeExcludedApp(a))),
          ]),
          const SizedBox(height: 8),
          SettingsRow(
            label: 'Skip what password managers mark as sensitive',
            control: SettingsToggle(
              key: const ValueKey('toggle-sensitive'),
              value: d.store.value.skipSensitive,
              onChanged: (v) => d.store.update((x) => x.copyWith(skipSensitive: v)),
            ),
          ),
        ]),
        SettingsGroup(title: 'Add an app', width: 420, rows: [
          Row(children: [
            SettingsTextInput(
              key: ValueKey('add-app-$_formKey'),
              value: '',
              hint: 'e.g. org.keepassxc.KeePassXC',
              width: 280,
              mono: true,
              onSubmitted: (_) {},
              onChanged: (v) => _draft = v,
              onEnter: () => _add(_draft),
            ),
            const SizedBox(width: 8),
            PrimaryBtn('Add', keys: '↵', onPressed: () => _add(_draft)),
          ]),
          const SizedBox(height: 6),
          Text('The desktop app id, as in its .desktop file', style: ClippyText.sans(12, color: c.ink(c.t3))),
          if (offered.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text('Detected', style: ClippyText.sans(12, color: c.ink(c.t3))),
            const SizedBox(height: 6),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final a in offered) chip(a.name, onTap: () => _add(a.appId)),
            ]),
          ],
        ]),
      ]),
    );
  }
}
