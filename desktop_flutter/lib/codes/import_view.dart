import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../panel/panel_model.dart';
import '../settings/controls.dart';
import '../ui/primitives.dart';
import '../ui/tokens.dart';
import 'codes_controller.dart';
import 'ente.dart';
import 'otp.dart';
import 'otpauth.dart';

enum _Step { choose, unlock, decrypting, review, done }

/// Import from Ente Auth (P09-26–P09-34): Choose export → Unlock → Review →
/// Done. Decrypted secrets live only in this flow, until Import, leaving,
/// or 10 minutes.
class ImportView extends StatefulWidget {
  const ImportView({super.key, required this.controller, this.downloads});
  final CodesController controller;

  /// Where recent exports are offered from; ~/Downloads by default.
  final String? downloads;

  @override
  State<ImportView> createState() => _ImportViewState();
}

class _ImportViewState extends State<ImportView> {
  final _focus = FocusNode(debugLabel: 'import');
  _Step _step = _Step.choose;
  String? _path, _content, _error;
  String _pathDraft = '', _password = '';
  EnteParseResult? _parsed;
  List<bool> _dupes = const [];
  final _chosen = <int>{};
  int _imported = 0, _seconds = 0;
  bool _deleted = false;
  Timer? _decryptTick, _expiry;
  Completer<void>? _cancel;

  CodesController get k => widget.controller;
  PanelModel get m => k.model;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_keepFocus);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_keepFocus);
    _cancelNow();
    _decryptTick?.cancel();
    _expiry?.cancel();
    _parsed = null; // the secrets go with the flow (P09-32)
    _focus.dispose();
    super.dispose();
  }

  /// Cancel once: completing twice threw in dispose and skipped the rest of
  /// it, keeping decrypted items alive (final review, M4, I3).
  void _cancelNow() {
    final c = _cancel;
    if (c != null && !c.isCompleted) c.complete();
  }

  void _keepFocus() {
    final p = FocusManager.instance.primaryFocus;
    if (p == _focus || (p != null && _focus.descendants.contains(p))) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final now = FocusManager.instance.primaryFocus;
      if (mounted && now != _focus && !(now != null && _focus.descendants.contains(now))) _focus.requestFocus();
    });
  }

  /// The five newest exports in ~/Downloads: regular files only (a link
  /// would then be refused), each stat'd once, listed once per Choose.
  late List<File> _recent = _listRecent();

  List<File> _listRecent() {
    final dir = widget.downloads ?? p.join(Platform.environment['HOME'] ?? '', 'Downloads');
    try {
      final files = <(File, DateTime)>[
        for (final e in Directory(dir).listSync(followLinks: false))
          if (e is File && _exportName(e.path)) (e, e.statSync().modified),
      ]..sort((a, b) => b.$2.compareTo(a.$2));
      return [for (final (f, _) in files.take(5)) f];
    } on FileSystemException {
      return const [];
    }
  }

  static bool _exportName(String path) {
    final lower = path.toLowerCase();
    return lower.endsWith('.json') || lower.endsWith('.txt');
  }

  void _fail(String message) => setState(() => _error = message);

  /// A file the user named (P09-27): a regular .json or .txt, 4 MB at most.
  void _load(String raw) {
    final path = raw.trim().startsWith('~/') ? p.join(Platform.environment['HOME'] ?? '', raw.trim().substring(2)) : raw.trim();
    if (path.isEmpty) return;
    // Pasted text (an export, a link) rather than a path.
    if (path.contains('://') || path.startsWith('{') || path.contains('\n')) return _take(raw, null);
    if (!_exportName(path)) return _fail('Choose the .txt or .json file Ente Auth exported.');
    if (FileSystemEntity.typeSync(path, followLinks: false) != FileSystemEntityType.file) {
      return _fail('There’s no file at that path.');
    }
    final f = File(path);
    final String text;
    try {
      if (f.lengthSync() > 4 * 1024 * 1024) return _fail('That file is over 4 MB, too big for an Ente Auth export.');
      text = f.readAsStringSync();
    } on FileSystemException {
      return _fail('That file can’t be read.');
    } on FormatException {
      return _fail('That file isn’t text, so it isn’t an Ente Auth export.');
    }
    _take(text, path);
  }

  void _take(String content, String? path) {
    if (!k.codes.storage.available) return _fail(k.codes.keyringProblem);
    switch (detectEnteInput(content)) {
      case EnteInput.shareLink:
        return _fail('Share links carry only temporary codes, not the secrets. Export your codes from Ente Auth '
            'instead: Settings → Data → Export codes.');
      case EnteInput.unrecognised:
        return _fail('This doesn’t look like an Ente Auth export.');
      case EnteInput.encrypted:
        setState(() {
          _content = content;
          _path = path;
          _error = null;
          _step = _Step.unlock;
        });
      case EnteInput.plain:
        _path = path;
        _review(parseEntePlain(content));
    }
  }

  void _review(EnteParseResult r) {
    if (r.items.isEmpty) return _fail('No codes found in this export.');
    _expiry?.cancel();
    _expiry = Timer(const Duration(minutes: 10), () {
      if (!mounted) return;
      setState(() {
        _parsed = null;
        _step = _Step.choose;
        _error = 'The import timed out. Choose the file again.';
      });
    });
    setState(() {
      _parsed = r;
      _dupes = [for (final p in r.items) k.codes.isDuplicate(p.secret, p.issuer, p.account)];
      _chosen
        ..clear()
        ..addAll([for (var i = 0; i < r.items.length; i++) if (!_dupes[i]) i]);
      _error = null;
      _step = _Step.review;
    });
  }

  Future<void> _unlock() async {
    final content = _content;
    if (content == null || _password.isEmpty) return;
    final cancel = _cancel = Completer<void>();
    setState(() {
      _step = _Step.decrypting;
      _seconds = 0;
      _error = null;
    });
    _decryptTick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() => _seconds++));
    try {
      final text = await decryptInIsolate(content, _password, cancel: cancel.future);
      if (!mounted) return;
      _review(parseEntePlain(text));
    } on WrongPasswordError {
      if (mounted) {
        setState(() {
          _step = _Step.unlock;
          _password = ''; // the field comes back empty: so does the password
          _error = 'Wrong password: the export couldn’t be decrypted.';
        });
      }
    } on EnteError catch (e) {
      if (mounted) {
        setState(() {
          _step = _Step.unlock;
          _password = '';
          _error = e.message == 'Cancelled.' ? null : e.message;
        });
      }
    } finally {
      _decryptTick?.cancel();
    }
  }

  void _import() {
    final r = _parsed;
    if (r == null) return;
    final n = k.codes.importAll([for (final i in _chosen.toList()..sort()) r.items[i]]);
    _expiry?.cancel();
    setState(() {
      _parsed = null;
      _imported = n;
      _step = _Step.done;
    });
  }

  /// Only the exact file chosen, only a regular .json or .txt (P09-33).
  void _deleteExport() {
    final path = _path;
    if (path == null || !_exportName(path)) return;
    if (FileSystemEntity.typeSync(path, followLinks: false) != FileSystemEntityType.file) return;
    try {
      File(path).deleteSync();
      setState(() => _deleted = true);
    } on FileSystemException {
      _fail('The export file couldn’t be deleted.');
    }
  }

  void _openCodes() {
    m.closeCodesScreen();
    m.setTab(PanelTab.codes);
  }

  /// Ctrl V on Choose: an export's text keeps its lines. The one-line field
  /// joined them, so N codes came in as one (final review, M4, I2). A plain
  /// path is left to the field.
  Future<void> _pasteExport() async {
    final text = await k.codes.readText();
    if (!mounted || text == null) return;
    if (text.contains('\n') || text.contains('://') || text.trimLeft().startsWith('{')) {
      _take(text, null);
    } else {
      _load(text);
    }
  }

  /// Esc steps back (P09-34).
  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    if (_step == _Step.choose &&
        e.logicalKey == LogicalKeyboardKey.keyV &&
        HardwareKeyboard.instance.isControlPressed &&
        !HardwareKeyboard.instance.isAltPressed) {
      unawaited(_pasteExport());
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.escape) {
      switch (_step) {
        case _Step.decrypting:
          _cancelNow();
        case _Step.unlock || _Step.review:
          setState(() {
            _parsed = null;
            _step = _Step.choose;
            _error = null;
            _recent = _listRecent();
          });
        case _Step.choose || _Step.done:
          m.closeCodesScreen();
      }
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.enter && FocusManager.instance.primaryFocus == _focus) {
      if (_step == _Step.review) _import();
      if (_step == _Step.done) _openCodes();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    const steps = ['Choose export', 'Unlock', 'Review', 'Done'];
    final at = switch (_step) { _Step.choose => 0, _Step.unlock || _Step.decrypting => 1, _Step.review => 2, _Step.done => 3 };
    final body = LayoutBuilder(builder: (context, box) {
      _fieldWidth = (box.maxWidth - 48 - 90).clamp(140.0, 420.0);
      return SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(_narrow ? 16 : 24, 14, _narrow ? 16 : 24, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ...switch (_step) {
            _Step.choose => _choose(c),
            _Step.unlock => _unlockStep(c),
            _Step.decrypting => _decrypting(c),
            _Step.review => _reviewStep(c),
            _Step.done => _doneStep(c),
          },
          if (_error case final e?) ...[
            const SizedBox(height: 10),
            ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640), child: Text(e, style: ClippyText.sans(12, color: c.warnt))),
          ],
        ]),
      );
    });
    // The docked column (420) has no room for the stepper beside the step:
    // it becomes one line above it (final review, M4, I5).
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: LayoutBuilder(builder: (context, box) {
        _narrow = box.maxWidth < 600;
        if (_narrow) {
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Text('Import from Ente Auth · ${at + 1} of 4 · ${steps[at]}',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: ClippyText.sans(13, weight: FontWeight.w600, color: c.fg)),
            ),
            Expanded(child: body),
          ]);
        }
        return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          width: 200,
          padding: const EdgeInsets.fromLTRB(16, 14, 12, 12),
          decoration: BoxDecoration(border: Border(right: BorderSide(color: c.ink(c.hl)))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Import from Ente Auth',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: ClippyText.sans(14, weight: FontWeight.w600, color: c.fg)),
            const SizedBox(height: 12),
            for (final (i, s) in steps.indexed)
              SizedBox(
                height: 28,
                child: Row(children: [
                  Text('${i + 1}', style: ClippyText.sans(12, tabular: true, color: i == at ? c.fg : c.ink(c.t3))),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(s,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: ClippyText.sans(13,
                            weight: i == at ? FontWeight.w500 : FontWeight.w400, color: i == at ? c.fg : c.ink(c.t3))),
                  ),
                ]),
              ),
          ]),
        ),
        Expanded(child: body),
      ]);
      }),
    );
  }

  bool _narrow = false;
  double _fieldWidth = 420;

  List<Widget> _choose(ClippyColors c) => [
        Text('In Ente Auth: Settings → Data → Export codes', style: ClippyText.sans(13, color: c.ink(c.t2))),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          SettingsTextInput(
            key: const ValueKey('import-path'),
            value: '',
            hint: '~/Downloads/ente-codes.txt, or paste the export',
            width: _fieldWidth,
            mono: true,
            autofocus: true,
            onSubmitted: (_) {},
            onChanged: (v) => _pathDraft = v,
            onEnter: () => _load(_pathDraft),
          ),
          PrimaryBtn('Open', keys: '↵', onPressed: () => _load(_pathDraft)),
        ]),
        if (_recent case final files when files.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text('Recent downloads', style: ClippyText.sans(12, color: c.ink(c.t3))),
          for (final f in files)
            TextBtn(p.basename(f.path), key: ValueKey('recent-${p.basename(f.path)}'), onPressed: () => _load(f.path)),
        ],
      ];

  List<Widget> _unlockStep(ClippyColors c) => [
        Text('This export is encrypted. Enter the password you set when exporting.',
            style: ClippyText.sans(13, color: c.ink(c.t2))),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          SettingsTextInput(
            key: const ValueKey('import-password'),
            value: '',
            hint: 'Export password',
            width: _fieldWidth.clamp(140.0, 300.0),
            obscure: true,
            autofocus: true,
            onSubmitted: (_) {},
            onChanged: (v) => _password = v,
            onEnter: _unlock,
          ),
          PrimaryBtn('Unlock', keys: '↵', onPressed: _unlock),
        ]),
      ];

  List<Widget> _decrypting(ClippyColors c) => [
        Text('Decrypting… ${_seconds}s', style: ClippyText.sans(13, tabular: true, color: c.fg)),
        const SizedBox(height: 10),
        SizedBox(width: 320, child: LinearProgressIndicator(minHeight: 2, color: c.ring, backgroundColor: c.ink(0.12))),
        const SizedBox(height: 10),
        TextBtn('Cancel', keys: 'Esc', onPressed: () => _cancel?.complete()),
      ];

  List<Widget> _reviewStep(ClippyColors c) {
    final r = _parsed!;
    final dupes = _dupes.where((d) => d).length;
    final counts = [
      '${r.items.length} ${r.items.length == 1 ? 'code' : 'codes'}',
      if (r.trashed > 0) '${r.trashed} in Ente’s trash skipped',
      if (dupes > 0) '$dupes already in Clippy',
      if (r.invalid > 0) '${r.invalid} unreadable skipped',
    ].join(' · ');
    return [
      Text(counts, style: ClippyText.sans(13, color: c.ink(c.t2))),
      const SizedBox(height: 8),
      Wrap(spacing: 0, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
        TextBtn('Select all', onPressed: () => setState(() {
          _chosen.addAll([for (var i = 0; i < r.items.length; i++) if (!_dupes[i]) i]);
        })),
        TextBtn('None', onPressed: () => setState(_chosen.clear)),
        const SizedBox(width: 12),
        PrimaryBtn('Import ${_chosen.length} ${_chosen.length == 1 ? 'code' : 'codes'}', keys: '↵',
            onPressed: _chosen.isEmpty ? null : _import),
      ]),
      const SizedBox(height: 6),
      Wrap(spacing: 16, runSpacing: 2, children: [
        for (final (i, item) in r.items.indexed) _row(c, i, item),
      ]),
    ];
  }

  Widget _row(ClippyColors c, int i, ParsedOtp item) {
    final dupe = _dupes[i];
    final on = _chosen.contains(i);
    return Pressable(
      key: ValueKey('import-row-$i'),
      onPressed: () => dupe ? null : setState(() => on ? _chosen.remove(i) : _chosen.add(i)),
      builder: (context, hover) => Opacity(
        opacity: dupe ? 0.45 : 1,
        child: SizedBox(
          width: 300,
          height: 28,
          child: Row(children: [
            Container(
              width: 14,
              height: 14,
              decoration: BoxDecoration(
                color: on ? c.pri : null,
                borderRadius: BorderRadius.circular(3),
                border: Border.all(color: on ? c.pri : c.ink(c.t3)),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                  [item.issuer.isEmpty ? 'Unnamed' : item.issuer, if (item.account.isNotEmpty) item.account].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: ClippyText.sans(13, color: c.fg)),
            ),
            Text(dupe ? 'in Clippy' : (item.kind == OtpKind.totp ? '' : item.kind == OtpKind.hotp ? 'HOTP' : 'Steam'),
                style: ClippyText.sans(11, color: c.ink(c.t3))),
          ]),
        ),
      ),
    );
  }

  List<Widget> _doneStep(ClippyColors c) => [
        Text('$_imported ${_imported == 1 ? 'code' : 'codes'} imported',
            style: ClippyText.sans(18, weight: FontWeight.w600, color: c.fg)),
        const SizedBox(height: 6),
        Text('They’re generated on this computer, never saved to history or sent to your phone.',
            style: ClippyText.sans(13, color: c.ink(c.t2))),
        const SizedBox(height: 12),
        Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          PrimaryBtn('Open codes', keys: '↵', onPressed: _openCodes),
          if (_path != null)
            _deleted
                ? Text('Export file deleted', style: ClippyText.sans(12, color: c.ink(c.t3)))
                : TextBtn('Delete export file', onPressed: _deleteExport),
        ]),
      ];
}
