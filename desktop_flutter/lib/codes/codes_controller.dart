import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/settings.dart';
import '../panel/panel_model.dart';
import '../paste/paste_service.dart';
import 'codes_service.dart';

/// The Codes segment's state (P09-01–P09-18): which code is selected, the
/// session's mask, and a card's "Pasted" or "Copied" line for 8 s. The search
/// field keeps focus, so the panel's keys call in here while Codes is open.
class CodesController extends ChangeNotifier {
  CodesController({
    required this.codes,
    required this.model,
    required this.settings,
    required this.pasteText,
    this.screenSharing,
    this.focusedAppName,
    this.downloads,
    int Function()? nowMs,
  }) : _now = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch) {
    codes.addListener(_changed);
    model.addListener(_onModel);
    screenSharing?.addListener(_changed);
  }

  final CodesService codes;
  final PanelModel model;

  /// Where Ente import offers recent exports from (~/Downloads when null);
  /// tests point it at a fixture so they never list the real folder.
  final String? downloads;
  final Settings Function() settings;

  /// Pastes text as Clippy's own write and hides the panel (P09-06).
  final void Function(String text, PasteMode mode) pasteText;
  final ValueListenable<bool>? screenSharing;
  final String? Function()? focusedAppName;
  final int Function() _now;

  int? _selected;
  bool _flipMask = false;
  final _status = <int, String>{};
  final _statusTimers = <int, Timer>{};
  String _lastQuery = '';

  int nowMs() => _now();

  void _changed() => notifyListeners();

  void _onModel() {
    if (model.query != _lastQuery) {
      _lastQuery = model.query;
      notifyListeners();
    }
  }

  /// The codes the search matches: issuer, account and tags (P09-15).
  List<CodeEntry> get visible {
    final q = model.query.trim().toLowerCase();
    final all = codes.list();
    if (q.isEmpty) return all;
    return [
      for (final c in all)
        if (c.issuer.toLowerCase().contains(q) || c.account.toLowerCase().contains(q) || c.tags.any((t) => t.toLowerCase().contains(q)))
          c,
    ];
  }

  int get total => codes.count();

  CodeEntry? get selected {
    final v = visible;
    if (v.isEmpty) return null;
    return v.firstWhere((c) => c.id == _selected, orElse: () => v.first);
  }

  void select(int id) {
    _selected = id;
    notifyListeners();
  }

  void move(int delta) {
    final v = visible;
    if (v.isEmpty) return;
    final i = v.indexWhere((c) => c.id == selected?.id);
    select(v[((i < 0 ? 0 : i) + delta) % v.length].id);
  }

  /// Masked: Mask codes, flipped by Ctrl M for the session, and always while
  /// the screen is shared (P09-10, P06-12).
  bool get masking => (settings().codesMask != _flipMask) || sharing;
  bool get sharing => screenSharing?.value ?? false;

  void toggleMask() {
    _flipMask = !_flipMask;
    notifyListeners();
  }

  String? statusOf(int id) => _status[id];

  void _say(int id, String text) {
    _status[id] = text;
    _statusTimers[id]?.cancel();
    _statusTimers[id] = Timer(const Duration(seconds: 8), () {
      _status.remove(id);
      _statusTimers.remove(id);
      notifyListeners();
    });
    notifyListeners();
  }

  /// Enter: the code into the app below; the card says so for 8 s (P09-06).
  void paste(PasteMode mode) {
    final c = selected;
    if (c == null) return;
    final code = codes.codeFor(c.id, _now());
    if (code == null) return;
    final app = focusedAppName?.call();
    _say(c.id, app == null ? 'Pasted · not saved to history' : 'Pasted into $app · not saved to history');
    pasteText(code, mode);
    codes.armClearAfterPaste(code);
  }

  /// A click on a card: that code, pasted as Enter pastes it (onto the
  /// clipboard and into the app below), with no Enter after it (owner,
  /// 2026-11-13). The card's own buttons (HOTP's Next) don't get here.
  void click(int id) {
    select(id);
    paste(PasteMode.normal);
  }

  /// Ctrl C (P09-07).
  Future<void> copy() async {
    final c = selected;
    if (c == null) return;
    if (await codes.copy(c.id, nowMs: _now()) != null) _say(c.id, 'Copied · not saved to history');
  }

  void togglePin() {
    final c = selected;
    if (c != null) codes.setPinned(c.id, !c.pinned);
  }

  /// Ctrl N on an HOTP code (P09-12).
  void hotpNext() {
    final c = selected;
    if (c != null) codes.hotpNext(c.id);
  }

  @override
  void dispose() {
    codes.removeListener(_changed);
    model.removeListener(_onModel);
    screenSharing?.removeListener(_changed);
    for (final t in _statusTimers.values) {
      t.cancel();
    }
    super.dispose();
  }
}
