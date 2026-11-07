import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';

import '../app/mem.dart' show logLine;
import '../capture/secret.dart';
import '../data/clip.dart';
import '../data/clippy_db.dart';
import 'clip_meta.dart' show parseCssColor;

enum PanelTab { all, favourites, codes }

enum PanelScreen { list, edit, settings, colour, codesAdd, codesImport, codesManage, pair }

/// What floats over the panel. All of these close when it hides (plan 2a,
/// Call 17).
sealed class PanelOverlay {
  const PanelOverlay();
}

class TypeMenu extends PanelOverlay {
  const TypeMenu();
}

class ContextMenu extends PanelOverlay {
  const ContextMenu({required this.clipId, required this.at});
  final int clipId;
  final Offset at;
}

class Palette extends PanelOverlay {
  const Palette({this.clipId});

  /// The clip it acts on, fixed when it opens: a clip arriving meanwhile
  /// doesn't take its actions (final review M4).
  final int? clipId;
}

class Sheet extends PanelOverlay {
  const Sheet();
}

class Tip extends PanelOverlay {
  const Tip(this.step);
  final int step;
}

enum ToastTone { ok, warn }

class Toast {
  const Toast(this.text, {this.tone = ToastTone.ok, this.action, this.onAction});
  final String text;
  final ToastTone tone;
  final String? action;
  final VoidCallback? onAction;
}

enum EscapeResult { cleared, closedOverlay, leftView, hide }

typedef Counts = ({int total, int favourites, Map<ContentType, int> byType});

/// The panel's state. It lives outside the widget tree, which is unmounted on
/// every hide (spec §5.5), so the search, token, tab, selection,
/// multi-selection and edit draft survive between opens (P03-08).
class PanelModel extends ChangeNotifier {
  PanelModel(
      {required this.db,
      DateTime Function()? now,
      this.toastFor = const Duration(milliseconds: 2400),
      this.screenSharing,
      this.linkPreviews,
      this.hasCodes = false})
      : now = now ?? DateTime.now {
    screenSharing?.addListener(_onSharing);
  }

  /// Sharing starts: revealed secrets mask again (final review, M3).
  void _onSharing() {
    if ((screenSharing?.value ?? false) && _revealed.isNotEmpty) {
      _revealed.clear();
      _changed();
    }
  }

  /// A secret-looking clip (never syncs), worked out once per clip.
  bool isSecret(ClipSummary c) => _maskable[c.id] ??= isMaskedClip(c);

  /// The Codes segment exists (M4): Alt reaches it.
  final bool hasCodes;

  /// Link previews are on: links list with their fetched titles (P08-08).
  final bool Function()? linkPreviews;

  /// The extension's SetScreenSharing: no revealing while it's true.
  final ValueListenable<bool>? screenSharing;

  /// Secrets revealed with Ctrl U, until the panel hides (plan 3 Call 4).
  final _revealed = <int>{};

  /// Drawn masked: a secret-looking clip that isn't revealed. Worked out once
  /// per clip (a clip's preview never changes), not on every card build.
  bool isMasked(ClipSummary c) => isSecret(c) && !_revealed.contains(c.id);
  final _maskable = <int, bool>{};
  bool isRevealed(int id) => _revealed.contains(id);

  /// Ctrl U (X§3.2.2 "Reveal"): shows a masked clip, or masks it again.
  /// Refused while the screen is shared.
  void toggleReveal(int id) {
    if (_revealed.remove(id)) {
      _changed();
      return;
    }
    if (screenSharing?.value ?? false) {
      showToast('Can’t reveal while your screen is shared', tone: ToastTone.warn);
      return;
    }
    _revealed.add(id);
    _changed();
  }

  final ClippyDb db;
  final DateTime Function() now;
  final Duration toastFor;

  String _query = '';
  ContentType? _type;
  DateToken? _date;
  int _dateCount = 0;
  PanelTab _tab = PanelTab.all;
  List<ClipSummary> _clips = const [];
  Counts _counts = (total: 0, favourites: 0, byType: const {});
  int? _selected;
  final _chosen = <int>{};
  int? _anchor;
  PanelScreen _view = PanelScreen.list;
  int? _editing;
  String? _draft;
  PanelOverlay? _overlay;
  Toast? _toast;
  Timer? _toastTimer;
  bool _disposed = false;

  String get query => _query;
  ContentType? get typeToken => _type;
  DateToken? get dateToken => _date;

  /// A type or date token is in the search box.
  bool get hasToken => _type != null || _date != null;

  /// The placeholder's count for the tokens set (P02-10 ~): the type's, or
  /// with a date token, the clips matching both (plan 8 Call 4).
  int get tokenCount => _date != null ? _dateCount : _type != null ? _counts.byType[_type] ?? 0 : _counts.total;
  PanelTab get tab => _tab;
  List<ClipSummary> get clips => _clips;
  Counts get counts => _counts;
  int? get selectedId => _selected;
  ClipSummary? get selected => _byId(_selected);
  int get selectedIndex => _clips.indexWhere((c) => c.id == _selected);

  /// The multi-selection in the order it was chosen: the numbers on the cards
  /// and the paste order (Panel v2 S6; v0.4.2 used list order, P04-12).
  /// A Shift range joins in list order. Clips not listed now are left out.
  List<int> get chosen {
    final listed = {for (final c in _clips) c.id};
    return [for (final id in _chosen) if (listed.contains(id)) id];
  }
  bool get multi => chosen.isNotEmpty;
  PanelScreen get view => _view;
  int? get editingId => _editing;
  String? get editDraft => _draft;
  PanelOverlay? get overlay => _overlay;
  Toast? get toast => _toast;

  ClipSummary? _byId(int? id) {
    if (id == null) return null;
    for (final c in _clips) {
      if (c.id == id) return c;
    }
    return null;
  }

  ClipQuery get _clipQuery => ClipQuery(
      text: _query,
      type: _type,
      date: _date,
      now: now(),
      favouritesOnly: _tab == PanelTab.favourites,
      previews: linkPreviews?.call() ?? false);

  /// Lists again. The selection stays on its clip while it's listed, else
  /// moves to the first (P02-11).
  void refresh() {
    _clips = db.queryClips(_clipQuery);
    if (_maskable.length > _clips.length * 2) _maskable.clear(); // forget clips long gone
    // Colour detail's clip went (deleted, pruned): back to the list.
    if (_view == PanelScreen.colour && db.summaryOf(_colourId ?? -1) == null) {
      _view = PanelScreen.list;
      _colourId = null;
    }
    _counts = db.counts();
    _dateCount = _date == null ? 0 : db.countClips(ClipQuery(type: _type, date: _date, now: now()));
    if (_byId(_selected) == null) _selected = _clips.isEmpty ? null : _clips.first.id;
    _changed();
  }

  void setQuery(String q) {
    if (q == _query) return;
    _query = q;
    refresh();
  }

  void setType(ContentType? t) {
    _type = t;
    refresh();
  }

  /// The date token (plan 8 Call 4): one at a time, so another replaces it.
  void setDate(DateToken? d) {
    _date = d;
    refresh();
  }

  /// Backspace on an empty query (P02-08): the date token first, then the
  /// type; false when there's no token.
  bool removeLastToken() {
    if (_date != null) {
      setDate(null);
      return true;
    }
    if (_type == null) return false;
    setType(null);
    return true;
  }

  void setTab(PanelTab t) {
    _tab = t;
    refresh();
  }

  /// Alt (P02-09): All, Favourites, then Codes when there's a codes view.
  void toggleFavouritesTab() => setTab(switch (_tab) {
        PanelTab.all => PanelTab.favourites,
        PanelTab.favourites => hasCodes ? PanelTab.codes : PanelTab.all,
        PanelTab.codes => PanelTab.all,
      });

  /// Moves the selection, wrapping at both ends (P02-21).
  void move(int delta) {
    if (_clips.isEmpty) return;
    final i = selectedIndex < 0 ? 0 : selectedIndex;
    select(_clips[(i + delta) % _clips.length].id);
  }

  void select(int id) {
    _selected = id;
    _anchor = id;
    _changed();
  }

  /// Ctrl+click (P04-09).
  void toggleChosen(int id) {
    if (!_chosen.remove(id)) _chosen.add(id);
    _anchor = id;
    _changed();
  }

  /// Shift+click: everything from the anchor to [id] (P04-09).
  void chooseRangeTo(int id) {
    final from = _clips.indexWhere((c) => c.id == (_anchor ?? _selected));
    final to = _clips.indexWhere((c) => c.id == id);
    if (to < 0) return;
    final a = from < 0 ? to : from;
    for (var i = a < to ? a : to; i <= (a < to ? to : a); i++) {
      _chosen.add(_clips[i].id);
    }
    _changed();
  }

  /// Shift+arrows: the selected clip joins, the selection moves, and the clip
  /// it lands on joins too. No wrap.
  void extend(int delta) {
    final i = selectedIndex;
    if (i < 0) return;
    _chosen.add(_clips[i].id);
    final j = (i + delta).clamp(0, _clips.length - 1);
    _selected = _clips[j].id;
    _chosen.add(_selected!);
    _changed();
  }

  void clearChosen() {
    _chosen.clear();
    _changed();
  }

  /// Ctrl+S, the hover bar, the menu (P02-12).
  void toggleFavourite(int id) {
    db.toggleFavorite(id);
    refresh();
  }

  /// Ctrl+Shift+P, the hover bar, the menu (P02-14).
  void togglePin(int id) {
    db.togglePin(id);
    refresh();
  }

  /// Del; Shift+Del forces. A pinned or favourite clip stays, and the toast
  /// says how to delete it anyway (P02-16, plan 2a Call 13).
  void delete(int id, {bool force = false}) {
    if (!db.deleteClip(id, force: force)) {
      showToast('Pinned and favourite clips stay. Shift Del deletes it anyway.', tone: ToastTone.warn);
      return;
    }
    _chosen.remove(id);
    refresh();
  }

  /// Paste all (P04-12): the chosen text-shaped clips in the order chosen,
  /// joined by newlines; images and files are skipped. Null if none are text.
  String? chosenText() {
    final parts = <String>[];
    for (final id in chosen) {
      if (db.textOf(id) case final t?) parts.add(t);
    }
    return parts.isEmpty ? null : parts.join('\n');
  }

  /// Enter or "Paste all in order": the text to paste, and the selection
  /// cleared; with only images or files chosen, a toast says why and the
  /// selection stays (plan 2a deferred minor).
  String? takePasteAll() {
    final text = chosenText();
    if (text == null) {
      showToast("Nothing to paste: images and files can't be joined", tone: ToastTone.warn);
      return null;
    }
    clearChosen();
    return text;
  }

  /// Ctrl+M (P04-13): the chosen text clips become one new clip, selected.
  void mergeChosen() {
    final ids = chosen;
    final texts = ids.where((id) => _byId(id)?.isTextShaped ?? false).length;
    final r = db.merge(ids, nowMs: now().millisecondsSinceEpoch);
    if (r == null) {
      showToast('Merge needs two or more text clips', tone: ToastTone.warn);
      return;
    }
    _chosen.clear();
    refresh();
    select(r.id);
    showToast('Merged $texts clips into one');
  }

  /// Del with a multi-selection (P04-14): pinned and favourite clips stay.
  void deleteChosen() {
    final r = db.deleteMany(chosen);
    _chosen.clear();
    refresh();
    if (r.kept > 0) {
      showToast('Deleted ${r.deleted} · kept ${r.kept} pinned or favourite', tone: ToastTone.warn);
    } else {
      showToast('Deleted ${r.deleted} ${r.deleted == 1 ? 'clip' : 'clips'}');
    }
  }

  /// Onboarding tips (plan 2a Call 10): 0–2 is the next tip, 3 is done.
  int get tipStep => (int.tryParse(db.settingsRows()['ui_tip_step'] ?? '') ?? 0).clamp(0, 3);

  /// Shows the next tip once there's history to try it on.
  void showTipIfDue() {
    if (tipStep < 3 && _overlay == null && _view == PanelScreen.list && _counts.total > 0) openOverlay(Tip(tipStep));
  }

  void nextTip() {
    final next = tipStep + 1;
    db.setSetting('ui_tip_step', '$next');
    if (next < 3) {
      openOverlay(Tip(next));
    } else {
      closeOverlay();
    }
  }

  void skipTips() {
    db.setSetting('ui_tip_step', '3');
    closeOverlay();
  }

  /// A clip was captured: list again and select it, shown or hidden (P01-19).
  /// The editor keeps its own clip.
  void onNewClip(int id) {
    refresh();
    if (_byId(id) != null) {
      _selected = id;
      logLine('[panel] selected $id');
      _changed();
    }
  }

  /// Esc (PX-21, Panel v2): an overlay closes, then the editor, then the
  /// multi-selection clears, then the search and token; then the panel hides.
  EscapeResult escape() {
    if (_overlay != null) {
      closeOverlay();
      return EscapeResult.closedOverlay;
    }
    if (_view == PanelScreen.edit) {
      endEdit();
      return EscapeResult.leftView;
    }
    if (_view == PanelScreen.settings) {
      closeSettings();
      return EscapeResult.leftView;
    }
    if (_view == PanelScreen.colour) {
      closeColour();
      return EscapeResult.leftView;
    }
    if (isCodesScreen) {
      closeCodesScreen();
      return EscapeResult.leftView;
    }
    if (_chosen.isNotEmpty) {
      clearChosen();
      return EscapeResult.cleared;
    }
    if (_query.isNotEmpty || _type != null || _date != null) {
      _query = '';
      _type = null;
      _date = null;
      refresh();
      return EscapeResult.cleared;
    }
    // Codes: the search first, then back to the clips (P09-16).
    if (_tab == PanelTab.codes) {
      setTab(PanelTab.all);
      return EscapeResult.cleared;
    }
    return EscapeResult.hide;
  }

  void openOverlay(PanelOverlay o) {
    _overlay = o;
    _changed();
  }

  void closeOverlay() {
    _overlay = null;
    _changed();
  }

  /// The panel hid: overlays close; everything else stays (Call 17).
  void onHidden() {
    _overlay = null;
    _revealed.clear(); // secrets mask again

    logLine('[panel] state q=$_query tok=${_type?.name ?? ''}${_date == null ? '' : ' date=${_date!.name}'} '
        'sel=${_selected ?? ''}');
    _changed();
  }

  /// Ctrl+, and the gear (PX-17). The clips keep their query and selection
  /// underneath; the editor keeps its draft, so it isn't left for Settings.
  void openSettings() {
    if (_view == PanelScreen.edit) return;
    _overlay = null;
    _view = PanelScreen.settings;
    _changed();
  }

  void closeSettings() {
    if (_view != PanelScreen.settings) return;
    _view = PanelScreen.list;
    _changed();
  }

  bool _codesFromSettings = false;

  /// Whether the open codes screen goes back to Settings.
  bool get codesFromSettings => _codesFromSettings;

  bool get isCodesScreen =>
      _view == PanelScreen.codesAdd || _view == PanelScreen.codesImport || _view == PanelScreen.codesManage;

  /// Add, Import or Manage (P09-19, P09-26, P09-35); opened from Settings,
  /// they go back there (P09-37).
  void openCodesScreen(PanelScreen s, {bool fromSettings = false}) {
    _overlay = null;
    _codesFromSettings = fromSettings;
    _view = s;
    if (!fromSettings) _tab = PanelTab.codes;
    _changed();
  }

  void closeCodesScreen() {
    if (!isCodesScreen) return;
    _view = _codesFromSettings ? PanelScreen.settings : PanelScreen.list;
    _changed();
  }

  int? _colourId;

  /// The colour clip shown in colour detail.
  int? get colourId => _colourId;

  /// Colour detail (S4; P07-01): Space, Ctrl+Space, Ctrl E or Edit on a
  /// colour. One Clippy can't read says so.
  void openColour(int id) {
    final c = _byId(id) ?? db.summaryOf(id);
    if (c == null || c.type != ContentType.color) return;
    if (parseCssColor(c.preview) == null) {
      showToast('That isn’t a colour Clippy can read', tone: ToastTone.warn);
      return;
    }
    _overlay = null;
    _colourId = id;
    _view = PanelScreen.colour;
    _changed();
  }

  void closeColour() {
    if (_view != PanelScreen.colour) return;
    _view = PanelScreen.list;
    _colourId = null;
    _changed();
  }

  void toggleSettings() => _view == PanelScreen.settings ? closeSettings() : openSettings();

  /// Pair a phone (P11-01): Ctrl K, the empty state, the caption, Devices.
  void openPair() {
    if (_view == PanelScreen.edit) return;
    _overlay = null;
    _view = PanelScreen.pair;
    _changed();
  }

  void closePair() {
    if (_view != PanelScreen.pair) return;
    _view = PanelScreen.list;
    _changed();
  }

  /// Rename F2 from the Pair view: Devices opens with this phone's field.
  String? renameDeviceRequest;

  /// Ctrl+E, the hover bar, the menu (P05-01). A colour opens colour detail,
  /// as v0.4.2's E did; images and files can't be edited (P05-09).
  void startEdit(int id) {
    final c = _byId(id) ?? db.summaryOf(id);
    if (c == null) return;
    if (c.type == ContentType.color) return openColour(id);
    // A masked secret isn't opened as text (final review, M3).
    if (isMasked(c)) {
      showToast('Reveal it first with Ctrl U', tone: ToastTone.warn);
      return;
    }
    const names = {ContentType.image: 'image', ContentType.file: 'file'};
    if (names[c.type] case final name?) {
      showToast("Edit isn't available for $name clips", tone: ToastTone.warn);
      return;
    }
    _view = PanelScreen.edit;
    _editing = id;
    _draft = null;
    _changed();
  }

  void setDraft(String text) {
    _draft = text;
    _changed();
  }

  void endEdit() {
    _view = PanelScreen.list;
    _editing = null;
    _draft = null;
    _changed();
  }

  /// A toast for [toastFor] (2.4 s, PX-25). The timer lives here, not in a
  /// widget, and dies with the model.
  void showToast(String text, {ToastTone tone = ToastTone.ok, String? action, VoidCallback? onAction}) {
    _toast = Toast(text, tone: tone, action: action, onAction: onAction);
    _toastTimer?.cancel();
    _toastTimer = Timer(toastFor, () {
      _toast = null;
      _changed();
    });
    _changed();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    screenSharing?.removeListener(_onSharing);
    _disposed = true;
    _toastTimer?.cancel();
    super.dispose();
  }
}
