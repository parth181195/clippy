import '../codes/codes_service.dart';
import '../data/clippy_db.dart';
import '../data/settings_store.dart';
import '../panel/panel_model.dart';
import 'actions_section.dart';
import 'codes_section.dart';
import 'devices_section.dart';
import 'exclusions_section.dart';
import 'general_section.dart';
import 'layout_section.dart';
import 'settings_view.dart';
import 'shortcuts_section.dart';
import '../shell/gnome_shortcuts.dart';
import '../sync/sync_service.dart';

/// What the sections act on.
class SettingsDeps {
  const SettingsDeps({required this.model, required this.store, required this.db, this.gnome, this.codes, this.sync});
  final PanelModel model;
  final SettingsStore store;
  final ClippyDb db;

  /// Two-factor codes; without it the section isn't shown.
  final CodesService? codes;

  /// Pairing and sync; without it Devices isn't shown.
  final SyncService? sync;

  /// Looks up GNOME's own bindings for the conflict warnings (PX-08).
  final GnomeShortcuts? gnome;
}

/// The sections so far (PX-23 ~): About (M7) arrives with its milestone.
List<SettingsSectionDef> defaultSettingsSections(SettingsDeps d) => [
      SettingsSectionDef(
          id: 'general', title: 'General', description: 'History and what Clippy keeps.', build: (_) => GeneralSection(deps: d)),
      SettingsSectionDef(
          id: 'shortcuts',
          title: 'Shortcuts',
          description: 'Global shortcuts. Clippy keeps them registered with GNOME, and changes apply at once.',
          build: (_) => ShortcutsSection(deps: d)),
      SettingsSectionDef(
          id: 'exclusions',
          title: 'Exclusions',
          description: 'Copies made while one of these apps is focused are never kept or sent to your phone.',
          build: (_) => ExclusionsSection(deps: d)),
      if (d.codes != null)
        SettingsSectionDef(
            id: 'codes',
            title: 'Two-factor codes',
            description: 'Generated on this computer from secrets in the system keyring. Never kept in history or '
                'sent to your phone.',
            build: (_) => CodesSection(deps: d)),
      SettingsSectionDef(
          id: 'layout',
          title: 'Layout',
          description: 'How the panel looks and where it sits.',
          build: (_) => LayoutSection(deps: d)),
      if (d.sync != null)
        SettingsSectionDef(
            id: 'devices',
            title: 'Devices',
            description: 'Phones that sync with this computer over your network, end-to-end encrypted.',
            build: (_) => DevicesSection(deps: d)),
      SettingsSectionDef(
          id: 'actions',
          title: 'Actions',
          description: 'Your own commands in the right-click menu, by type.',
          build: (_) => ActionsSection(deps: d)),
    ];
