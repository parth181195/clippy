import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../panel/panel_model.dart';
import '../settings/controls.dart';
import '../ui/primitives.dart';
import '../ui/sideways.dart';
import '../ui/tokens.dart';
import 'code_card.dart';
import 'codes_controller.dart';
import 'codes_service.dart';
import 'otp.dart';
import 'otpauth.dart';

/// Add a code (P09-19, P09-21): paste an `otpauth://` link, or type it in;
/// a live preview of the code either way. Enter adds; Esc goes back.
class AddCodeView extends StatefulWidget {
  const AddCodeView({super.key, required this.controller});
  final CodesController controller;

  @override
  State<AddCodeView> createState() => _AddCodeViewState();
}

class _AddCodeViewState extends State<AddCodeView> {
  final _focus = FocusNode(debugLabel: 'add-code');
  String _link = '', _issuer = '', _account = '', _secret = '';
  OtpKind _kind = OtpKind.totp;
  int _digits = 6, _period = 30;
  OtpAlgorithm _algorithm = OtpAlgorithm.sha1;
  String? _error;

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
    _focus.dispose();
    super.dispose();
  }

  /// Focus that leaves the form (a click on a button) comes back to it, so
  /// Esc still works.
  void _keepFocus() {
    final p = FocusManager.instance.primaryFocus;
    if (p == _focus || (p != null && _focus.descendants.contains(p))) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final now = FocusManager.instance.primaryFocus;
      if (mounted && now != _focus && !(now != null && _focus.descendants.contains(now))) _focus.requestFocus();
    });
  }

  /// What the form would add, or why not.
  ({OtpParams? params, String? issuer, String? account, String? error}) get _draft {
    if (_link.trim().isNotEmpty) {
      try {
        final p = parseOtpauth(_link);
        return (params: p, issuer: p.issuer, account: p.account, error: null);
      } on OtpauthError catch (e) {
        return (params: null, issuer: null, account: null, error: e.message);
      }
    }
    if (_secret.trim().isEmpty) return (params: null, issuer: null, account: null, error: null);
    if (!isValidBase32(_secret)) {
      return (params: null, issuer: null, account: null, error: 'The secret isn’t valid base32.');
    }
    final steam = _kind == OtpKind.steam;
    return (
      params: OtpParams(
          kind: _kind,
          secret: normSecret(_secret),
          algorithm: _algorithm,
          digits: steam ? 5 : _digits,
          period: steam ? 30 : _period,
          counter: 0),
      issuer: _issuer,
      account: _account,
      error: null,
    );
  }

  void _add() {
    if (!k.codes.storage.available) return;
    final d = _draft;
    final p = d.params;
    if (p == null) {
      setState(() => _error = d.error ?? 'Paste an otpauth:// link, or type in the secret.');
      return;
    }
    final r = _link.trim().isNotEmpty
        ? k.codes.addUri(_link)
        : k.codes.add(CodeInput(
            issuer: _issuer, account: _account, secret: p.secret, kind: p.kind, algorithm: p.algorithm, digits: p.digits,
            period: p.period));
    if (r.error != null) {
      setState(() => _error = r.error);
      return;
    }
    k.select(r.id!);
    final issuer = k.codes.list().firstWhere((c) => c.id == r.id).issuer;
    m.closeCodesScreen();
    m.showToast('Added $issuer');
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    if (e.logicalKey == LogicalKeyboardKey.escape) {
      m.closeCodesScreen();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    final keyring = k.codes.storage.available;
    final d = _draft;
    final p = d.params;
    final now = k.nowMs();
    String? code;
    try {
      if (p != null) code = generate(p, now);
    } catch (_) {}
    final error = !keyring ? k.codes.keyringProblem : (_error ?? d.error);
    Widget input(String key, String hint, ValueChanged<String> on,
            {double width = 220, bool mono = false, bool autofocus = false}) =>
        SettingsTextInput(
          key: ValueKey(key),
          value: '',
          hint: hint,
          width: width,
          mono: mono,
          autofocus: autofocus,
          onSubmitted: (_) {},
          onChanged: (v) => setState(() {
            on(v);
            _error = null;
          }),
          onEnter: _add,
        );
    Widget label(String s) => SizedBox(
        height: 22, child: Text(s, style: ClippyText.sans(12, color: c.ink(c.t3))));
    // Wide: the form and the preview side by side. Narrow (the docked
    // column, 420): one column that scrolls, with the error and Add right
    // under the link, so a refused Enter is seen (final review, M4, I5).
    return Focus(
      focusNode: _focus,
      onKeyEvent: _onKey,
      child: LayoutBuilder(builder: (context, box) {
        final wide = box.maxWidth >= 900;
        final width = wide ? 520.0 : (box.maxWidth - 40).clamp(200.0, 520.0);
        final actions = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (error != null) ...[Text(error, style: ClippyText.sans(12, color: c.warnt)), const SizedBox(height: 8)],
          Row(children: [
            PrimaryBtn('Add', keys: '↵', onPressed: keyring ? _add : null),
            const SizedBox(width: 6),
            Flexible(child: TextBtn('Cancel', keys: 'Esc', onPressed: m.closeCodesScreen)),
          ]),
        ]);
        final form = SizedBox(
          width: width,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Add a code', style: ClippyText.sans(14, weight: FontWeight.w600, color: c.fg)),
            const SizedBox(height: 10),
            label('Paste an otpauth:// link'),
            input('add-link', 'otpauth://totp/…', (v) => _link = v, width: wide ? 500 : width, mono: true, autofocus: true),
            if (!wide) ...[const SizedBox(height: 10), actions],
            const SizedBox(height: 12),
            label('Or type it in'),
            Wrap(spacing: 8, runSpacing: 8, children: [
              input('add-issuer', 'Issuer', (v) => _issuer = v, width: 160),
              input('add-account', 'Account', (v) => _account = v, width: 160),
              input('add-secret', 'Secret (base32)', (v) => _secret = v, width: 160, mono: true),
            ]),
            const SizedBox(height: 8),
            Wrap(spacing: 18, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
              SettingsSegmented<OtpKind>(
                options: const [(OtpKind.totp, 'TOTP'), (OtpKind.hotp, 'HOTP'), (OtpKind.steam, 'Steam')],
                value: _kind,
                onChanged: (v) => setState(() => _kind = v),
              ),
              SettingsSegmented<int>(
                options: const [(6, '6'), (7, '7'), (8, '8')],
                value: _digits,
                enabled: _kind != OtpKind.steam,
                onChanged: (v) => setState(() => _digits = v),
              ),
              SettingsSegmented<int>(
                options: const [(30, '30 s'), (60, '60 s')],
                value: _period,
                enabled: _kind == OtpKind.totp,
                onChanged: (v) => setState(() => _period = v),
              ),
              SettingsSegmented<OtpAlgorithm>(
                options: const [(OtpAlgorithm.sha1, 'SHA1'), (OtpAlgorithm.sha256, 'SHA256'), (OtpAlgorithm.sha512, 'SHA512')],
                value: _algorithm,
                enabled: _kind != OtpKind.steam,
                onChanged: (v) => setState(() => _algorithm = v),
              ),
            ]),
          ]),
        );
        final preview = SizedBox(
          width: wide ? 300 : width,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            label('Preview'),
            const SizedBox(height: 4),
            if (p != null) ...[
              Text((d.issuer ?? '').isEmpty ? 'Unnamed' : d.issuer!,
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: ClippyText.sans(15, weight: FontWeight.w600, color: c.fg)),
              if ((d.account ?? '').isNotEmpty)
                Text(d.account!, maxLines: 1, overflow: TextOverflow.ellipsis, style: ClippyText.sans(12, color: c.ink(c.t3))),
              const SizedBox(height: 10),
              if (code != null)
                Text(groupCode(code), style: ClippyText.mono(30, weight: FontWeight.w600, color: c.fg)),
              const SizedBox(height: 6),
              Text(
                  [
                    p.kind == OtpKind.totp ? 'TOTP' : p.kind == OtpKind.hotp ? 'HOTP' : 'Steam',
                    if (p.kind != OtpKind.steam) '${p.digits} digits',
                    if (p.kind != OtpKind.hotp) '${p.period} s',
                    if (p.kind != OtpKind.steam) p.algorithm.dbName,
                  ].join(' · '),
                  style: ClippyText.sans(12, color: c.ink(c.t3))),
            ] else
              Text('The code shows here as you type.', style: ClippyText.sans(13, color: c.ink(c.t3))),
            if (wide) ...[const SizedBox(height: 12), actions],
          ]),
        );
        const pad = EdgeInsets.fromLTRB(20, 14, 20, 12);
        return wide
            ? SidewaysScrollView(
                padding: pad,
                child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start, children: [form, const SizedBox(width: 32), preview]),
              )
            : SingleChildScrollView(
                padding: pad,
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start, children: [form, const SizedBox(height: 16), preview]),
              );
      }),
    );
  }
}
