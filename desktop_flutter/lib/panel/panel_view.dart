import 'dart:math';
import 'package:flutter/material.dart';

import '../app/app_info.dart';
import '../app/update_check.dart';
import '../data/clippy_db.dart';
import '../data/settings.dart';
import '../data/settings_store.dart';
import '../ui/theme_choice.dart';
import '../ui/tokens.dart';
import '../app/incognito.dart';
import '../codes/add_code_view.dart';
import '../codes/codes_controller.dart';
import '../codes/codes_view.dart';
import '../codes/import_view.dart';
import '../codes/manage_view.dart';
import '../sync/sync_service.dart';
import 'pair_view.dart';
import 'sync_caption.dart';
import 'transfers_pane.dart';
import 'cards/clip_card.dart' show cardHeight;
import 'incognito_banner.dart';
import 'layouts/layout.dart';
import 'layouts/mosaic.dart';
import 'layouts/sectioned.dart';
import 'layouts/spotlight.dart';
import 'layouts/vertical.dart';
import '../settings/sections.dart';
import '../settings/settings_view.dart';
import '../shell/gnome_shortcuts.dart';
import '../paste/paste_service.dart';
import 'footer.dart';
import 'edit_view.dart';
import 'empty_state.dart';
import 'header.dart';
import 'keymap.dart';
import 'panel_callbacks.dart';
import 'panel_model.dart';
import 'strip.dart';
import 'toast_view.dart';
import 'colour_detail.dart';
import 'context_menu.dart';
import 'menu_parts.dart';
import 'multi_footer.dart';
import 'onboarding_tip.dart';
import 'palette.dart';
import 'shortcuts_sheet.dart';
import 'type_menu.dart';

export 'footer.dart' show footerActionsFor;
export 'panel_callbacks.dart';

/// The panel (design extract §3): header 56, body 288, footer 36. It reads
/// [model], which outlives it (the tree is unmounted on every hide).
class PanelView extends StatefulWidget {
  const PanelView({
    super.key,
    required this.model,
    required this.db,
    required this.on,
    required this.controller,
    required this.panelChord,
    this.pasteLastChord = '',
    this.screenshotChord = '',
    this.showTips = false,
    this.settings,
    this.settingsSections,
    this.docked,
    this.translucentWindow = false,
    this.gnome,
    this.incognito,
    this.codes,
    this.sync,
    this.updates,
    this.appInfo,
    this.openUrl,
  });

  /// About (M7): the update check, its facts and a way to open links.
  final UpdateCheck? updates;
  final Future<AppInfo> Function()? appInfo;
  final void Function(String url)? openUrl;

  /// The Codes segment (M4).
  final CodesController? codes;

  /// Pairing and sync (M5).
  final SyncService? sync;

  /// Capture paused (P06-02): the pill, the banner, shorter cards and the
  /// paused caption.
  final Incognito? incognito;

  /// For Settings → Shortcuts' conflict warnings.
  final GnomeShortcuts? gnome;

  /// Where the window was placed when it was last shown ("bottom", "left"…):
  /// a new position applies when the panel next opens (P03-19). Null (tests)
  /// means the setting.
  final String Function()? docked;

  /// The window got an RGBA visual at start (plan 2b Call 10).
  final bool translucentWindow;

  /// Settings' sections; [defaultSettingsSections] unless a test gives its own.
  final List<SettingsSectionDef>? settingsSections;

  /// Live settings: theme, layout, density. Null (tests) means the defaults.
  final SettingsStore? settings;

  final PanelModel model;
  final ClippyDb db;
  final PanelCallbacks on;
  final ScrollController controller;

  /// The open-panel shortcut as the user bound it, for the first-run text
  /// and the sheet; paste-last's too.
  final String panelChord;
  final String pasteLastChord;

  /// Take a screenshot's chord (M6), for the sheet; empty when unset.
  final String screenshotChord;

  /// Show the onboarding tips while they're due (the app does; tests opt in).
  final bool showTips;

  @override
  State<PanelView> createState() => PanelViewState();
}

class PanelViewState extends State<PanelView> {
  static final _noTransfers = ChangeNotifier();
  late final TextEditingController search = TextEditingController(text: widget.model.query);
  final searchFocus = FocusNode(debugLabel: 'search');
  final typeMenuKey = GlobalKey<TypeMenuState>();
  final contextMenuKey = GlobalKey<ContextMenuState>();

  MenuNav? _openMenu() => switch (m.overlay) {
        TypeMenu() => typeMenuKey.currentState,
        ContextMenu() => contextMenuKey.currentState,
        _ => null,
      };

  PanelOverlay? _overlay;

  PanelModel get m => widget.model;

  @override
  void initState() {
    super.initState();
    m.addListener(_syncSearch);
    if (widget.showTips) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) m.showTipIfDue();
      });
    }
  }

  @override
  void dispose() {
    m.removeListener(_syncSearch);
    search.dispose();
    searchFocus.dispose();
    super.dispose();
  }

  late PanelScreen _screen = widget.model.view;

  /// The model can clear the query (Esc); the field follows, caret at the end.
  /// Leaving the editor gives the search field its focus back.
  void _syncSearch() {
    // Closing the palette or the sheet (or leaving the editor, below) hands
    // focus back.
    if ((_overlay is Palette && m.overlay is! Palette) || (_overlay is Sheet && m.overlay is! Sheet)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        // Colour detail takes its own keys back.
        if (mounted && m.view == PanelScreen.list) searchFocus.requestFocus();
      });
    }
    _overlay = m.overlay;
    if (m.view != _screen) {
      _screen = m.view;
      if (_screen == PanelScreen.list) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) searchFocus.requestFocus();
        });
      }
    }
    if (search.text != m.query) {
      search.value = TextEditingValue(text: m.query, selection: TextSelection.collapsed(offset: m.query.length));
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) => ListenableBuilder(
          listenable: Listenable.merge([m, ?widget.settings, ?widget.incognito]),
          builder: (context, _) {
            final s = widget.settings?.value ?? const Settings();
            // Without a store (tests), the default look: OLED.
            final platform = MediaQuery.platformBrightnessOf(context);
            final colours = widget.settings == null ? ClippyColors.oled() : themeFor(s, platform);
            final opacity = panelOpacity(s, platform, rgbaWindow: widget.translucentWindow);
            return Theme(
              data: clippyTheme(colours),
              child: ColoredBox(
                key: const ValueKey('panel-bg'),
                color: colours.bg.withValues(alpha: opacity),
                child: _panel(context, box, s),
              ),
            );
          },
        ),
      );

  PanelLayout _layout(Settings s) => layoutFor(s, docked: widget.docked?.call());

  bool get _paused => widget.incognito?.on ?? false;

  /// The transfers pane beside the list (or above the footer, docked)
  /// while any transfer shows (P12-05); the layout gets the rest.
  Widget _withTransfers(BoxConstraints box, bool vertical, Widget Function(BoxConstraints) body) {
    final t = widget.sync?.transfers;
    if (t == null) return body(box);
    return ListenableBuilder(
      listenable: t,
      builder: (context, _) {
        if (t.rows.isEmpty) return body(box);
        if (vertical) {
          return Column(children: [Expanded(child: body(box)), TransfersPane(transfers: t, vertical: true)]);
        }
        final rest = box.copyWith(maxWidth: (box.maxWidth - TransfersPane.width).clamp(0.0, double.infinity));
        return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TransfersPane(transfers: t),
          Expanded(child: body(rest)),
        ]);
      },
    );
  }

  Widget _body(BoxConstraints box, Settings s) {
    final layout = _layout(s);
    final density = densityFrom(s.density);
    final Widget body = switch (layout) {
      PanelLayout.mosaic => Mosaic(
          model: m, db: widget.db, controller: widget.controller, on: widget.on, density: density, short: _paused),
      PanelLayout.sectioned =>
        Sectioned(model: m, db: widget.db, on: widget.on, panelWidth: box.maxWidth, density: density),
      PanelLayout.spotlight => Spotlight(model: m, db: widget.db, on: widget.on, density: density),
      PanelLayout.vertical => Vertical(model: m, db: widget.db, on: widget.on, density: density),
      PanelLayout.cards => Strip(model: m, db: widget.db, controller: widget.controller, on: widget.on, panelWidth: box.maxWidth,
          density: density, itemHeight: _paused ? 232 : cardHeight),
    };
    return KeyedSubtree(key: ValueKey('layout-${layout.name}'), child: body);
  }

  Widget _panel(BuildContext context, BoxConstraints box, Settings s) {
            final store = widget.settings;
            if (m.view == PanelScreen.settings && store != null) {
              return Stack(children: [
                Positioned.fill(
                  child: SettingsView(
                    model: m,
                    store: store,
                    vertical: _layout(s) == PanelLayout.vertical,
                    sections: widget.settingsSections ??
                        defaultSettingsSections(
                            SettingsDeps(
                                model: m,
                                store: store,
                                db: widget.db,
                                gnome: widget.gnome,
                                codes: widget.codes?.codes,
                                sync: widget.sync,
                                updates: widget.updates,
                                appInfo: widget.appInfo,
                                openUrl: widget.openUrl)),
                  ),
                ),
                if (m.toast case final toast?) Positioned(right: 16, bottom: 16, child: ToastView(toast: toast)),
              ]);
            }
            final editing = m.view == PanelScreen.edit;
            final colour = m.view == PanelScreen.colour;
            final inCodes = widget.codes != null && m.tab == PanelTab.codes;
            final colourClip = colour ? widget.db.summaryOf(m.colourId ?? -1) : null;
            final vertical = _layout(s) == PanelLayout.vertical;
            // Only Cards has the stage; elsewhere the footer carries the actions.
            final stageShowing =
                _layout(s) == PanelLayout.cards && !editing && !m.multi && m.selected != null;
            final overlay = m.overlay;
            return PanelKeys(
                model: m,
                on: widget.on,
                menu: _openMenu,
                searchFocused: () => searchFocus.hasPrimaryFocus,
                caretAtEnd: () => search.selection.baseOffset < 0 || search.selection.baseOffset >= search.text.length,
                enabled: !editing && !colour && !m.isCodesScreen && m.view != PanelScreen.pair && overlay is! Palette,
                codes: widget.codes,
                searchHasSelection: () => !search.selection.isCollapsed,
                child: Stack(children: [
              Column(children: [
                Header(
                    model: m,
                    on: widget.on,
                    search: search,
                    focus: searchFocus,
                    readOnly: editing || colour || m.isCodesScreen || m.view == PanelScreen.pair,
                    vertical: vertical,
                    incognito: _paused),
                if (_paused && !editing) IncognitoBanner(incognito: widget.incognito!, vertical: vertical),
                Expanded(
                  child: editing
                      ? EditView(
                          key: ValueKey(m.editingId),
                          model: m,
                          db: widget.db,
                          pasteNew: (id) => widget.on.paste(id, PasteMode.normal),
                          vertical: vertical,
                        )
                      : m.view == PanelScreen.codesAdd && widget.codes != null
                          ? AddCodeView(controller: widget.codes!)
                          : m.view == PanelScreen.codesImport && widget.codes != null
                          ? ImportView(controller: widget.codes!, downloads: widget.codes!.downloads)
                          : m.view == PanelScreen.codesManage && widget.codes != null
                          ? ManageView(controller: widget.codes!, vertical: vertical)
                          : m.view == PanelScreen.pair && widget.sync != null
                          ? PairView(
                              model: m,
                              sync: widget.sync!,
                              vertical: vertical,
                              onRenamePhone: (id) {
                                m.renameDeviceRequest = id;
                                widget.settings?.update((v) => v.copyWith(uiSettingsSection: 'devices'));
                                m.closePair();
                                m.openSettings();
                              })
                          : inCodes
                          ? CodesView(controller: widget.codes!, vertical: vertical)
                          : colourClip != null
                          ? ColourDetail(
                              key: ValueKey(colourClip.id), model: m, clip: colourClip, on: widget.on, vertical: vertical)
                          : _withTransfers(
                              box,
                              vertical,
                              (b) => m.clips.isEmpty
                                  ? EmptyState(model: m, on: widget.on, panelChord: widget.panelChord)
                                  : _body(b, s)),
                ),
                if (inCodes && !editing)
                  CodesFooter(controller: widget.codes!)
                else if (m.multi && !editing)
                  MultiFooter(model: m, on: widget.on, vertical: vertical)
                else
                  Footer(
                      model: m,
                      stageShowing: stageShowing,
                      actionsOff: editing,
                      colourView: colour,
                      vertical: vertical,
                      caption: widget.on.caption != null
                          ? SyncCaptionView(
                              caption: widget.on.caption!,
                              listenable: widget.sync,
                              onDevices: widget.on.devices,
                              onPair: widget.on.pair,
                              onRetry: widget.on.retrySync == null
                                  ? null
                                  : () async {
                                      final msg = await widget.on.retrySync!();
                                      if (msg != null) m.showToast(msg);
                                    })
                          : (_paused ? const PausedCaption() : null)),
              ]),
              if (overlay is TypeMenu) ...[
                Positioned.fill(child: GestureDetector(onTap: m.closeOverlay, behavior: HitTestBehavior.opaque)),
                // Kept inside the column (420) as well as the strip (plan 8 Call 5).
                Positioned(
                    left: max(8.0, min(44.0, box.maxWidth - TypeMenuView.width - 8)),
                    top: 52,
                    child: TypeMenuView(key: typeMenuKey, model: m)),
              ],
              if (overlay is ContextMenu) ...[
                Positioned.fill(child: GestureDetector(onTap: m.closeOverlay, behavior: HitTestBehavior.opaque)),
                CustomSingleChildLayout(
                  delegate: AnchoredLayout(overlay.at),
                  child: ContextMenuView(
                      key: contextMenuKey, model: m, db: widget.db, clipId: overlay.clipId, on: widget.on),
                ),
              ],
              if (overlay is Palette)
                Positioned.fill(child: PaletteView(model: m, db: widget.db, on: widget.on, clipId: overlay.clipId)),
              // Docked, under the two 44 h header rows and across the column
              // (plan 8 Call 5); in the strip, under the search row (X§3.11).
              if (overlay is Tip)
                vertical
                    ? Positioned(
                        key: const ValueKey('onboarding-tip'),
                        left: 16,
                        right: 16,
                        top: 106,
                        child: OnboardingTip(model: m, step: overlay.step, width: null))
                    : Positioned(
                        key: const ValueKey('onboarding-tip'),
                        left: 12,
                        top: 58,
                        child: OnboardingTip(model: m, step: overlay.step)),
              if (overlay is Sheet)
                Positioned.fill(
                  child: ShortcutsSheet(
                      model: m,
                      panelChord: widget.panelChord,
                      pasteLastChord: widget.pasteLastChord,
                      screenshotChord: widget.screenshotChord,
                      vertical: vertical),
                ),
              if (m.toast case final toast?)
                vertical
                    // The column is narrower than a toast can be. Above the
                    // footer and the transfer rows shown (P12-09), as they change.
                    ? ListenableBuilder(
                        listenable: widget.sync?.transfers ?? _noTransfers,
                        builder: (context, _) => Positioned(
                            left: 16,
                            right: 16,
                            bottom: 76 +
                                TransfersPane.rowHeight *
                                    min(widget.sync?.transfers.rows.length ?? 0, TransfersPane.verticalRows),
                            child: Center(child: ToastView(toast: toast))))
                    : Positioned(right: 16, bottom: 48, child: ToastView(toast: toast)),
            ]));
  }
}
