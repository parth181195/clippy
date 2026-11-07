
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/clippy_db.dart';
import '../panel/clip_meta.dart' show relativeTime;
import '../sync/sync_service.dart';
import '../ui/primitives.dart';
import '../ui/tokens.dart';
import 'sections.dart';
import 'settings_view.dart';

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "3F2A 9C1B": the first 4 bytes of sha256(pubkey), to compare with the phone.
String keyFingerprint(List<int> pubkey) {
  final h = sha256.convert(pubkey).bytes.take(4).map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase()).join();
  return '${h.substring(0, 4)} ${h.substring(4)}';
}

/// A phone's sub-line (P11-15): "Android 15 · Clippy 0.4.0 · paired 12 Oct
/// 2026 · key 3F2A 9C1B".
String phoneDetails(PairedDevice d) {
  final at = DateTime.fromMillisecondsSinceEpoch(d.pairedAt);
  return [
    (d.os?.isNotEmpty ?? false) ? d.os! : 'Android',
    if (d.appVersion?.isNotEmpty ?? false) 'Clippy ${d.appVersion}',
    'paired ${at.day} ${_months[at.month - 1]} ${at.year}',
    d.pubkey.length == 32 ? 'key ${keyFingerprint(d.pubkey)}' : 'no key yet',
  ].join(' · ');
}

/// Settings → Devices (P11-15, P11-16, plan 5 Call 11): a row per phone with
/// Rename (F2) and Unpair (Del, asked inline), then Pair and what phones
/// need to reach this computer.
class DevicesSection extends StatefulWidget {
  const DevicesSection({super.key, required this.deps});
  final SettingsDeps deps;

  @override
  State<DevicesSection> createState() => _DevicesSectionState();
}

class _DevicesSectionState extends State<DevicesSection> {
  final _focus = FocusNode(debugLabel: 'devices');
  final _name = TextEditingController();
  final _nameFocus = FocusNode(debugLabel: 'device-name');
  String? _selected, _renaming, _confirming;
  String? _address;

  SyncService get sync => widget.deps.sync!;

  @override
  void initState() {
    super.initState();
    // Rename F2 from the Pair view lands here with that phone's name open.
    final asked = widget.deps.model.renameDeviceRequest;
    widget.deps.model.renameDeviceRequest = null;
    if (asked != null) WidgetsBinding.instance.addPostFrameCallback((_) => _startRename(asked));
    _nameFocus.addListener(() {
      if (!_nameFocus.hasFocus && _renaming != null) _save();
    });
    sync.lanAddress().then((a) {
      if (mounted) setState(() => _address = a);
    });
  }

  @override
  void dispose() {
    _renaming = null;
    _name.dispose();
    _nameFocus.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _startRename(String id) {
    final phone = sync.phones().where((p) => p.device.deviceId == id).firstOrNull;
    if (phone == null) return;
    _name.text = phone.device.label;
    _name.selection = TextSelection(baseOffset: 0, extentOffset: _name.text.length);
    setState(() {
      _selected = id;
      _renaming = id;
      _confirming = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _nameFocus.requestFocus();
    });
  }

  void _save() {
    final id = _renaming;
    if (id == null) return;
    _renaming = null;
    sync.rename(id, _name.text); // blank clears: the phone's own name shows
    if (mounted) {
      setState(() {});
      _focus.requestFocus();
    }
  }

  Future<void> _unpair(String id) async {
    setState(() => _confirming = null);
    await sync.unpair(id);
    if (mounted) setState(() {});
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.escape) {
      if (_renaming != null) {
        setState(() => _renaming = null);
        _focus.requestFocus();
        return KeyEventResult.handled;
      }
      if (_confirming != null) {
        setState(() => _confirming = null);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored; // Settings closes
    }
    if (FocusManager.instance.primaryFocus != _focus) return KeyEventResult.ignored;
    final id = _selected ?? sync.phones().firstOrNull?.device.deviceId;
    if (id == null) return KeyEventResult.ignored;
    if (_confirming != null && (k == LogicalKeyboardKey.delete || k == LogicalKeyboardKey.enter)) {
      _unpair(_confirming!);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.f2) {
      _startRename(id);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.delete) {
      setState(() => _confirming = id);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: ListenableBuilder(
        listenable: sync,
        builder: (context, _) {
          final phones = sync.phones();
          final now = DateTime.now();
          return SettingsGroups([
            SettingsGroup(title: 'Phones', width: 640, rows: [
              if (phones.isEmpty) Text('No phones paired yet', style: ClippyText.sans(13, color: c.ink(c.t3))),
              for (final p in phones) _row(c, p, now),
            ]),
            SettingsGroup(title: 'Pair', width: 300, rows: [
              Align(
                alignment: Alignment.centerLeft,
                child: PrimaryBtn(phones.isEmpty ? 'Pair a phone' : 'Pair another phone',
                    onPressed: () {
                      widget.deps.model.closeSettings();
                      widget.deps.model.openPair();
                    }),
              ),
              const SizedBox(height: 8),
              if (_address != null)
                Text('Phones reach this computer at $_address, port ${sync.port}',
                    style: ClippyText.sans(12, color: c.ink(c.t3))),
              if (sync.portInUse)
                Text('Port ${sync.port} is in use by another program: phones can’t connect',
                    style: ClippyText.sans(12, color: c.warnt)),
              if (sync.listening && !sync.discoverable)
                Text('Network discovery is off (Avahi isn’t running). If this computer’s address changes, pair again.',
                    style: ClippyText.sans(12, color: c.ink(c.t3))),
            ]),
          ]);
        },
      ),
    );
  }

  Widget _row(ClippyColors c, PhoneStatus p, DateTime now) {
    final d = p.device;
    final selected = d.deviceId == _selected;
    final (dot, state, warn) = p.problem != null
        ? (DotState.warn, p.problem!, true)
        : p.notResponding
            ? (DotState.warn, 'Not responding', true)
            : p.connected
                ? (DotState.ok, 'Connected', false)
                : p.waiting > 0
                    ? (DotState.hollow, '${p.waiting} ${p.waiting == 1 ? 'clip' : 'clips'} waiting', true)
                    : (DotState.hollow,
                        d.lastSeen == 0 ? 'Offline' : 'Offline · last seen ${relativeTime(d.lastSeen, now).toLowerCase()}', false);
    if (_confirming == d.deviceId) {
      return SizedBox(
        height: 52,
        child: Row(children: [
          Expanded(
            child: Text('Unpair ${d.label}? It stops syncing until you pair it again.',
                maxLines: 2, style: ClippyText.sans(13, color: c.warnt)),
          ),
          TextBtn('Keep', keys: 'Esc', onPressed: () => setState(() => _confirming = null)),
          PrimaryBtn('Unpair', keys: 'Del ↵', onPressed: () => _unpair(d.deviceId)),
        ]),
      );
    }
    return GestureDetector(
      key: ValueKey('device-${d.deviceId}'),
      behavior: HitTestBehavior.opaque,
      onTap: () {
        setState(() => _selected = d.deviceId);
        _focus.requestFocus();
      },
      child: Container(
        height: 52,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(color: selected ? c.ink(0.05) : null, borderRadius: BorderRadius.circular(4)),
        child: Row(children: [
          StateDot(dot),
          const SizedBox(width: 10),
          Expanded(
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (_renaming == d.deviceId)
                SizedBox(
                  height: 24,
                  child: TextField(
                    key: const ValueKey('device-name'),
                    controller: _name,
                    focusNode: _nameFocus,
                    style: ClippyText.sans(14, weight: FontWeight.w500, color: c.fg),
                    cursorColor: c.ring,
                    onEditingComplete: () {},
                    onSubmitted: (_) => _save(),
                    decoration: InputDecoration.collapsed(hintText: d.name),
                  ),
                )
              else
                Text(d.label, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: ClippyText.sans(14, weight: FontWeight.w500, color: c.fg)),
              Text(phoneDetails(d), maxLines: 1, overflow: TextOverflow.ellipsis, style: ClippyText.sans(12, color: c.ink(c.t3))),
            ]),
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Text(state,
                maxLines: 1, overflow: TextOverflow.ellipsis, style: ClippyText.sans(12, color: warn ? c.warnt : c.ink(c.t3))),
          ),
          TextBtn('Rename', keys: 'F2', onPressed: () => _startRename(d.deviceId)),
          TextBtn('Unpair', keys: 'Del', onPressed: () => setState(() => _confirming = d.deviceId)),
        ]),
      ),
    );
  }
}
