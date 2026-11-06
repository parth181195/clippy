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
    _cancel?.complete();
    _decryptTick?.cancel();
    _expiry?.cancel();
    _parsed = null; // the secrets go with the flow (P09-32)
    _focus.dispose();
    super.dispose();
  }

  void _keepFocus() {
    final p = FocusManager.instance.primaryFocus;
    if (p == _focus || (p != null && _focus.descendants.contains(p))) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final now = FocusManager.instance.primaryFocus;
      if (mounted && now != _focus && !(now != null && _focus.descendants.contains(now))) _focus.requestFocus();
    });
  }

  List<File> get _recent {
    final dir = widget.downloads ?? p.join(Platform.environment['HOME'] ?? '', 'Downloads');
    try {
      final files = [
        for (final e in Directory(dir).listSync())
          if (e is File && (e.path.endsWith('.json') || e.path.endsWith('.txt'))) e,
      ]..sort((a, b) => b.statSync().modified.compareTo(a.statSync().modified));
      return files.take(5).toList();
    } on FileSystemException {
      return const [];
    }
  }

  void _fail(String message) => setState(() => _error = message);

  /// A file the user named (P09-27): a regular .json or .txt, 4 MB at most.
  void _load(String raw) {
    final path = raw.trim().startsWith('~/') ? p.join(Platform.environment['HOME'] ?? '', raw.trim().substring(2)) : raw.trim();
    if (path.isEmpty) return;
    // Pasted text (an export, a link) rather than a path.
    if (path.contains('://') || path.startsWith('{') || path.contains('\n')) return _take(raw, null);
    if (!(path.endsWith('.json') || path.endsWith('.txt'))) return _fail('Choose the .txt or .json file Ente Auth exported.');
    if (FileSystemEntity.typeSync(path, followLinks: false) != FileSystemEntityType.file) {
      return _fail('There’s no file at that path.');
    }
    final f = File(path);
    if (f.lengthSync() > 4 * 1024 * 1024) return _fail('That file is over 4 MB, too big for an Ente Auth export.');
    _take(f.readAsStringSync(), path);
  }

  void _take(String content, String? path) {
    if (!k.codes.storage.available) return _fail('No system keyring — codes can’t be stored.');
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
          _error = 'Wrong password: the export couldn’t be decrypted.';
        });
      }
    } on EnteError catch (e) {
      if (mounted) {
        setState(() {
          _step = _Step.unlock;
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
    if (path == null || !(path.endsWith('.json') || path.endsWith('.txt'))) return;
    if (FileSystemEntity.typeSync(path, followLinks: false) != FileSystemEntityType.file) return;
    File(path).deleteSync();
    setState(() => _deleted = true);
  }

  void _openCodes() {
    m.closeCodesScreen();
    m.setTab(PanelTab.codes);
  }

  /// Esc steps back (P09-34).
  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    if (e.logicalKey == LogicalKeyboardKey.escape) {
      switch (_step) {
        case _Step.decrypting:
          _cancel?.complete();
        case _Step.unlock || _Step.review:
          setState(() {
            _parsed = null;
            _step = _Step.choose;
            _error = null;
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
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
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
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 14, 24, 12),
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
                    constraints: const BoxConstraints(maxWidth: 640),
                    child: Text(e, style: ClippyText.sans(12, color: c.warnt))),
              ],
            ]),
          ),
        ),
      ]),
    );
  }

  List<Widget> _choose(ClippyColors c) => [
        Text('In Ente Auth: Settings → Data → Export codes', style: ClippyText.sans(13, color: c.ink(c.t2))),
        const SizedBox(height: 10),
        Row(children: [
          SettingsTextInput(
            key: const ValueKey('import-path'),
            value: '',
            hint: '~/Downloads/ente-codes.txt, or paste the export',
            width: 420,
            mono: true,
            autofocus: true,
            onSubmitted: (_) {},
            onChanged: (v) => _pathDraft = v,
            onEnter: () => _load(_pathDraft),
          ),
          const SizedBox(width: 8),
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
        Row(children: [
          SettingsTextInput(
            key: const ValueKey('import-password'),
            value: '',
            hint: 'Export password',
            width: 300,
            obscure: true,
            autofocus: true,
            onSubmitted: (_) {},
            onChanged: (v) => _password = v,
            onEnter: _unlock,
          ),
          const SizedBox(width: 8),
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
      Row(children: [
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
        Row(children: [
          PrimaryBtn('Open codes', keys: '↵', onPressed: _openCodes),
          if (_path != null) ...[
            const SizedBox(width: 6),
            _deleted
                ? Text('Export file deleted', style: ClippyText.sans(12, color: c.ink(c.t3)))
                : TextBtn('Delete export file', onPressed: _deleteExport),
          ],
        ]),
      ];
}
