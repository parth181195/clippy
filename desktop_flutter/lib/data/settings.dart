/// Settings, stored as text rows in the `settings` table with the same keys
/// and encoding as Electron v0.4.2 (`applySetting` / `settings:save` in
/// `desktop/electron/ipc.ts`): numbers as decimal text, booleans as
/// 'true' / 'false'.
class Settings {
  const Settings({
    this.theme = 'auto',
    this.layout = 'cards',
    this.density = 'comfortable',
    this.accent = '#E95678',
    this.panelPosition = 'bottom',
    this.hotkeyPanel = 'Ctrl+Alt+Shift+V',
    this.hotkeyPasteLast = 'Ctrl+Alt+V',
    this.hotkeyIncognito = 'Ctrl+Shift+I',
    this.hotkeyPickColor = '',
    this.hotkeyCodes = '',
    this.hotkeyScreenshot = '',
    this.historySize = 500,
    this.pollingMs = 300,
    this.soundOnCopy = true,
    this.notificationsOnCopy = false,
    this.linkPreviewsEnabled = false,
    this.autoSyncOutgoing = true,
    this.autoSyncIncoming = true,
    this.incognitoAutoDisableSecs = 300,
    this.autostart = true,
    this.windowTransparent = true,
    this.errorReporting = true,
    this.codesClearClipboard = true,
    this.codesMask = false,
    this.codesShowNext = true,
    this.skipSensitive = true,
    this.autoUpdateCheck = false,
    this.uiTipStep = 0,
    this.uiAccent,
    this.uiSettingsSection = 'general',
  });

  final String theme;
  final String layout;
  final String density;
  final String accent;
  final String panelPosition;
  final String hotkeyPanel;
  final String hotkeyPasteLast;
  final String hotkeyIncognito;
  final String hotkeyPickColor;
  final String hotkeyCodes;

  /// Take a screenshot (M6): optional, unset by default (`hotkey_screenshot`).
  final String hotkeyScreenshot;
  final int historySize;
  final int pollingMs;
  final bool soundOnCopy;
  final bool notificationsOnCopy;
  final bool linkPreviewsEnabled;
  final bool autoSyncOutgoing;
  final bool autoSyncIncoming;
  final int incognitoAutoDisableSecs;
  final bool autostart;
  final bool windowTransparent;
  final bool errorReporting;
  final bool codesClearClipboard;
  final bool codesMask;
  final bool codesShowNext;
  final bool skipSensitive;
  final bool autoUpdateCheck;

  /// Onboarding tips seen (0–3; 3 is done). New in 0.5 (plan 2a Call 10);
  /// Electron ignores keys it doesn't know.
  final int uiTipStep;

  /// The accent chosen in 0.5 (`ui_accent`), which wins over Electron's
  /// `accent`: Electron wrote its default Coral into every saved row, so
  /// that value alone can't mean the user chose it (plan 2b Call 3).
  final String? uiAccent;

  /// The Settings section open last (plan 2b Call 14).
  final String uiSettingsSection;

  Settings copyWith({
    String? theme,
    String? layout,
    String? density,
    String? accent,
    String? panelPosition,
    String? hotkeyPanel,
    String? hotkeyPasteLast,
    String? hotkeyIncognito,
    String? hotkeyPickColor,
    String? hotkeyCodes,
    String? hotkeyScreenshot,
    int? historySize,
    int? pollingMs,
    bool? soundOnCopy,
    bool? notificationsOnCopy,
    bool? linkPreviewsEnabled,
    bool? autoSyncOutgoing,
    bool? autoSyncIncoming,
    int? incognitoAutoDisableSecs,
    bool? autostart,
    bool? windowTransparent,
    bool? errorReporting,
    bool? codesClearClipboard,
    bool? codesMask,
    bool? codesShowNext,
    bool? skipSensitive,
    bool? autoUpdateCheck,
    int? uiTipStep,
    String? uiAccent,
    String? uiSettingsSection,
  }) =>
      Settings(
        theme: theme ?? this.theme,
        layout: layout ?? this.layout,
        density: density ?? this.density,
        accent: accent ?? this.accent,
        panelPosition: panelPosition ?? this.panelPosition,
        hotkeyPanel: hotkeyPanel ?? this.hotkeyPanel,
        hotkeyPasteLast: hotkeyPasteLast ?? this.hotkeyPasteLast,
        hotkeyIncognito: hotkeyIncognito ?? this.hotkeyIncognito,
        hotkeyPickColor: hotkeyPickColor ?? this.hotkeyPickColor,
        hotkeyCodes: hotkeyCodes ?? this.hotkeyCodes,
        hotkeyScreenshot: hotkeyScreenshot ?? this.hotkeyScreenshot,
        historySize: historySize ?? this.historySize,
        pollingMs: pollingMs ?? this.pollingMs,
        soundOnCopy: soundOnCopy ?? this.soundOnCopy,
        notificationsOnCopy: notificationsOnCopy ?? this.notificationsOnCopy,
        linkPreviewsEnabled: linkPreviewsEnabled ?? this.linkPreviewsEnabled,
        autoSyncOutgoing: autoSyncOutgoing ?? this.autoSyncOutgoing,
        autoSyncIncoming: autoSyncIncoming ?? this.autoSyncIncoming,
        incognitoAutoDisableSecs: incognitoAutoDisableSecs ?? this.incognitoAutoDisableSecs,
        autostart: autostart ?? this.autostart,
        windowTransparent: windowTransparent ?? this.windowTransparent,
        errorReporting: errorReporting ?? this.errorReporting,
        codesClearClipboard: codesClearClipboard ?? this.codesClearClipboard,
        codesMask: codesMask ?? this.codesMask,
        codesShowNext: codesShowNext ?? this.codesShowNext,
        skipSensitive: skipSensitive ?? this.skipSensitive,
        autoUpdateCheck: autoUpdateCheck ?? this.autoUpdateCheck,
        uiTipStep: uiTipStep ?? this.uiTipStep,
        uiAccent: uiAccent ?? this.uiAccent,
        uiSettingsSection: uiSettingsSection ?? this.uiSettingsSection,
      );

  factory Settings.fromRows(Map<String, String> rows) {
    const d = Settings();
    String str(String key, String fallback) => rows[key] ?? fallback;
    // Electron: parseInt(value, 10) || default, so 0 and junk fall back too.
    int number(String key, int fallback) {
      final v = int.tryParse(rows[key] ?? '');
      return v == null || v == 0 ? fallback : v;
    }

    bool flag(String key, bool fallback) => rows.containsKey(key) ? rows[key] == 'true' : fallback;

    return Settings(
      theme: str('theme', d.theme),
      layout: str('layout', d.layout),
      density: str('density', d.density),
      accent: str('accent', d.accent),
      panelPosition: str('panel_position', d.panelPosition),
      hotkeyPanel: str('hotkey_panel', d.hotkeyPanel),
      hotkeyPasteLast: str('hotkey_paste_last', d.hotkeyPasteLast),
      hotkeyIncognito: str('hotkey_incognito', d.hotkeyIncognito),
      hotkeyPickColor: str('hotkey_pick_color', d.hotkeyPickColor),
      hotkeyCodes: str('hotkey_codes', d.hotkeyCodes),
      hotkeyScreenshot: str('hotkey_screenshot', d.hotkeyScreenshot),
      historySize: number('history_size', d.historySize),
      pollingMs: number('polling_ms', d.pollingMs),
      soundOnCopy: flag('sound_on_copy', d.soundOnCopy),
      notificationsOnCopy: flag('notifications_on_copy', d.notificationsOnCopy),
      linkPreviewsEnabled: flag('link_previews_enabled', d.linkPreviewsEnabled),
      autoSyncOutgoing: flag('auto_sync_outgoing', d.autoSyncOutgoing),
      autoSyncIncoming: flag('auto_sync_incoming', d.autoSyncIncoming),
      incognitoAutoDisableSecs: number('incognito_auto_disable_secs', d.incognitoAutoDisableSecs),
      autostart: flag('autostart', d.autostart),
      windowTransparent: flag('window_transparent', d.windowTransparent),
      errorReporting: flag('error_reporting', d.errorReporting),
      codesClearClipboard: flag('codes_clear_clipboard', d.codesClearClipboard),
      codesMask: flag('codes_mask', d.codesMask),
      codesShowNext: flag('codes_show_next', d.codesShowNext),
      skipSensitive: flag('skip_sensitive', d.skipSensitive),
      autoUpdateCheck: flag('auto_update_check', d.autoUpdateCheck),
      uiTipStep: (int.tryParse(rows['ui_tip_step'] ?? '') ?? 0).clamp(0, 3),
      uiAccent: rows['ui_accent'],
      uiSettingsSection: str('ui_settings_section', d.uiSettingsSection),
    );
  }

  /// Every key, as Electron's `settings:save` writes them.
  Map<String, String> toRows() => {
        'theme': theme,
        'layout': layout,
        'density': density,
        'accent': accent,
        'panel_position': panelPosition,
        'hotkey_panel': hotkeyPanel,
        'hotkey_paste_last': hotkeyPasteLast,
        'hotkey_incognito': hotkeyIncognito,
        'history_size': '$historySize',
        'polling_ms': '$pollingMs',
        'sound_on_copy': '$soundOnCopy',
        'notifications_on_copy': '$notificationsOnCopy',
        'link_previews_enabled': '$linkPreviewsEnabled',
        'auto_sync_outgoing': '$autoSyncOutgoing',
        'auto_sync_incoming': '$autoSyncIncoming',
        'incognito_auto_disable_secs': '$incognitoAutoDisableSecs',
        'autostart': '$autostart',
        'window_transparent': '$windowTransparent',
        'error_reporting': '$errorReporting',
        'codes_clear_clipboard': '$codesClearClipboard',
        'codes_mask': '$codesMask',
        'codes_show_next': '$codesShowNext',
        'hotkey_pick_color': hotkeyPickColor,
        'hotkey_codes': hotkeyCodes,
        'hotkey_screenshot': hotkeyScreenshot,
        'skip_sensitive': '$skipSensitive',
        'auto_update_check': '$autoUpdateCheck',
        'ui_tip_step': '$uiTipStep',
        'ui_accent': ?uiAccent,
        'ui_settings_section': uiSettingsSection,
      };
}
