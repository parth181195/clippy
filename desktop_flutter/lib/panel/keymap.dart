import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../capture/secret.dart';
import '../codes/codes_controller.dart';
import '../codes/otp.dart';
import '../data/clip.dart';
import '../paste/paste_service.dart';
import 'panel_callbacks.dart';
import 'panel_model.dart';
import 'send_to_phone.dart';
import 'menu_parts.dart';

/// Panel v2's keys (design extract §5, plan 2a Calls 5–8). Typing always
/// searches: the search field keeps focus, and these shortcuts sit between it
/// and Flutter's text-editing shortcuts, so arrows, Enter and Esc act on the
/// list. A disabled action lets its key through: Backspace edits a query,
/// and `?` types once there's a query (Call 6).

class MoveIntent extends Intent {
  const MoveIntent(this.delta);
  final int delta;
}

class ExtendIntent extends Intent {
  const ExtendIntent(this.delta);
  final int delta;
}

class PasteIntent extends Intent {
  const PasteIntent(this.mode);
  final PasteMode mode;
}

class CopyOnlyIntent extends Intent {
  const CopyOnlyIntent();
}

class PickIntent extends Intent {
  const PickIntent(this.n);
  final int n;
}

class FavouriteIntent extends Intent {
  const FavouriteIntent();
}

/// Ctrl Shift S: Send to phone (plan 5 Call 12; Ctrl S is Favourite in v2).
class SendIntent extends Intent {
  const SendIntent();
}

class PinIntent extends Intent {
  const PinIntent();
}

class EditIntent extends Intent {
  const EditIntent();
}

class DeleteIntent extends Intent {
  const DeleteIntent({this.force = false});
  final bool force;
}

class OpenIntent extends Intent {
  const OpenIntent();
}

class MergeIntent extends Intent {
  const MergeIntent();
}

class PaletteIntent extends Intent {
  const PaletteIntent();
}

class TypeMenuIntent extends Intent {
  const TypeMenuIntent();
}

class SheetIntent extends Intent {
  const SheetIntent();
}

/// Space with an empty query, or Ctrl+Space: preview. Only colour detail is
/// designed (S4), so it acts on a colour clip; elsewhere Space types.
class PreviewIntent extends Intent {
  const PreviewIntent({this.always = false});

  /// Ctrl+Space works with a query too.
  final bool always;
}

/// Ctrl U: reveal a masked secret, or mask it again (plan 3 Call 4).
class RevealIntent extends Intent {
  const RevealIntent();
}

/// Ctrl C in Codes, when the search has no selection (P09-07).
class CopyCodeIntent extends Intent {
  const CopyCodeIntent();
}

/// Ctrl Shift A in Codes: Add a code (plan 4 Call 2).
class AddCodeIntent extends Intent {
  const AddCodeIntent();
}

/// Ctrl Shift O in Codes: Import from Ente Auth (plan 4 Call 2).
class ImportCodesIntent extends Intent {
  const ImportCodesIntent();
}

/// Ctrl Shift E in Codes: Manage codes (P09-35 ~).
class ManageCodesIntent extends Intent {
  const ManageCodesIntent();
}

/// Ctrl N on an HOTP code (P09-12).
class HotpNextIntent extends Intent {
  const HotpNextIntent();
}

/// Ctrl+Shift+I in the panel (P06-01).
class IncognitoIntent extends Intent {
  const IncognitoIntent();
}

/// Ctrl+, (PX-17).
class SettingsIntent extends Intent {
  const SettingsIntent();
}

class EscapeIntent extends Intent {
  const EscapeIntent();
}

class RemoveTokenIntent extends Intent {
  const RemoveTokenIntent();
}

const _digits = [
  LogicalKeyboardKey.digit1, LogicalKeyboardKey.digit2, LogicalKeyboardKey.digit3,
  LogicalKeyboardKey.digit4, LogicalKeyboardKey.digit5, LogicalKeyboardKey.digit6,
  LogicalKeyboardKey.digit7, LogicalKeyboardKey.digit8, LogicalKeyboardKey.digit9,
];

/// Arrows repeat; nothing that changes something does (plan 1 minor: held
/// Enter pasted more than once).
final Map<ShortcutActivator, Intent> panelShortcuts = {
  const SingleActivator(LogicalKeyboardKey.arrowLeft): const MoveIntent(-1),
  const SingleActivator(LogicalKeyboardKey.arrowUp): const MoveIntent(-1),
  const SingleActivator(LogicalKeyboardKey.arrowRight): const MoveIntent(1),
  const SingleActivator(LogicalKeyboardKey.arrowDown): const MoveIntent(1),
  const SingleActivator(LogicalKeyboardKey.arrowLeft, shift: true): const ExtendIntent(-1),
  const SingleActivator(LogicalKeyboardKey.arrowUp, shift: true): const ExtendIntent(-1),
  const SingleActivator(LogicalKeyboardKey.arrowRight, shift: true): const ExtendIntent(1),
  const SingleActivator(LogicalKeyboardKey.arrowDown, shift: true): const ExtendIntent(1),
  const SingleActivator(LogicalKeyboardKey.enter, includeRepeats: false): const PasteIntent(PasteMode.normal),
  const SingleActivator(LogicalKeyboardKey.numpadEnter, includeRepeats: false): const PasteIntent(PasteMode.normal),
  const SingleActivator(LogicalKeyboardKey.enter, shift: true, includeRepeats: false):
      const PasteIntent(PasteMode.plainText),
  const SingleActivator(LogicalKeyboardKey.enter, control: true, includeRepeats: false): const CopyOnlyIntent(),
  for (final (i, d) in _digits.indexed)
    SingleActivator(d, control: true, includeRepeats: false): PickIntent(i + 1),
  const SingleActivator(LogicalKeyboardKey.keyS, control: true, includeRepeats: false): const FavouriteIntent(),
  const SingleActivator(LogicalKeyboardKey.keyP, control: true, shift: true, includeRepeats: false): const PinIntent(),
  const SingleActivator(LogicalKeyboardKey.keyS, control: true, shift: true, includeRepeats: false): const SendIntent(),
  const SingleActivator(LogicalKeyboardKey.keyE, control: true, includeRepeats: false): const EditIntent(),
  const SingleActivator(LogicalKeyboardKey.delete, includeRepeats: false): const DeleteIntent(),
  const SingleActivator(LogicalKeyboardKey.delete, shift: true, includeRepeats: false): const DeleteIntent(force: true),
  const SingleActivator(LogicalKeyboardKey.keyO, control: true, includeRepeats: false): const OpenIntent(),
  const SingleActivator(LogicalKeyboardKey.keyM, control: true, includeRepeats: false): const MergeIntent(),
  const SingleActivator(LogicalKeyboardKey.keyK, control: true, includeRepeats: false): const PaletteIntent(),
  const SingleActivator(LogicalKeyboardKey.keyP, control: true, includeRepeats: false): const TypeMenuIntent(),
  const CharacterActivator('?', includeRepeats: false): const SheetIntent(),
  const SingleActivator(LogicalKeyboardKey.comma, control: true, includeRepeats: false): const SettingsIntent(),
  const SingleActivator(LogicalKeyboardKey.keyU, control: true, includeRepeats: false): const RevealIntent(),
  const SingleActivator(LogicalKeyboardKey.keyC, control: true, includeRepeats: false): const CopyCodeIntent(),
  const SingleActivator(LogicalKeyboardKey.keyN, control: true, includeRepeats: false): const HotpNextIntent(),
  const SingleActivator(LogicalKeyboardKey.keyA, control: true, shift: true, includeRepeats: false): const AddCodeIntent(),
  const SingleActivator(LogicalKeyboardKey.keyO, control: true, shift: true, includeRepeats: false):
      const ImportCodesIntent(),
  const SingleActivator(LogicalKeyboardKey.keyE, control: true, shift: true, includeRepeats: false):
      const ManageCodesIntent(),
  const SingleActivator(LogicalKeyboardKey.space, includeRepeats: false): const PreviewIntent(),
  const SingleActivator(LogicalKeyboardKey.space, control: true, includeRepeats: false): const PreviewIntent(always: true),
  const SingleActivator(LogicalKeyboardKey.keyI, control: true, shift: true, includeRepeats: false):
      const IncognitoIntent(),
  const SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false): const EscapeIntent(),
  const SingleActivator(LogicalKeyboardKey.backspace): const RemoveTokenIntent(),
};

/// Puts [panelShortcuts] over [child] and routes them to [model] and [on].
class PanelKeys extends StatefulWidget {
  const PanelKeys({super.key, required this.model, required this.on, required this.menu, required this.child,
      this.enabled = true, this.searchFocused, this.caretAtEnd, this.codes, this.searchHasSelection});

  /// The Codes segment: while its tab is open, the keys act on codes.
  final CodesController? codes;

  /// Ctrl C copies a code only when no search text is selected.
  final bool Function()? searchHasSelection;

  /// Enter pastes only from the search field; on a Tab-focused button it
  /// presses the button (plan 2a deferred minor). Null in tests means yes.
  final bool Function()? searchFocused;

  /// Del deletes the clip only with the caret at the query's end; inside a
  /// query it deletes the next character.
  final bool Function()? caretAtEnd;

  /// Off while editing: the editor's keys are its own (P03-23 ~).
  final bool enabled;

  final PanelModel model;
  final PanelCallbacks on;
  /// The list overlay that's open (type menu, context menu), if any: arrows
  /// and Enter drive it.
  final MenuNav? Function() menu;
  final Widget child;

  @override
  State<PanelKeys> createState() => _PanelKeysState();
}

class _PanelKeysState extends State<PanelKeys> {
  bool _altAlone = false;

  PanelModel get m => widget.model;
  PanelCallbacks get on => widget.on;
  MenuNav? get _menu => widget.menu();

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  /// Alt pressed and released with nothing between toggles Favourites (P02-09).
  bool _onKey(KeyEvent e) {
    final alt = e.logicalKey == LogicalKeyboardKey.altLeft || e.logicalKey == LogicalKeyboardKey.altRight;
    if (e is KeyDownEvent) {
      _altAlone = alt;
    } else if (e is KeyUpEvent && alt && _altAlone) {
      _altAlone = false;
      if (mounted && widget.enabled) m.toggleFavouritesTab();
    }
    return false;
  }

  ClipSummary? get _sel => m.selected;

  /// What a clip key acts on: the right-clicked clip while its menu is open,
  /// else the selection (final review C2).
  ClipSummary? get _target => switch (m.overlay) {
        ContextMenu(:final clipId) => m.db.summaryOf(clipId),
        _ => _sel,
      };

  /// A clip key acts on [_target], taken before the menu (if open) closes.
  void _onTarget(void Function(ClipSummary c) run) {
    final c = _target;
    if (c == null) return;
    if (m.overlay is ContextMenu) m.closeOverlay();
    run(c);
  }

  /// While the type menu is open only its own keys act; the rest fall
  /// through to the search field (plan 2a deferred minor).
  static const _menuKeys = {MoveIntent, PasteIntent, EscapeIntent, TypeMenuIntent};

  Action<T> _act<T extends Intent>(void Function(T intent) run, {bool Function(T intent)? enabled}) =>
      _PanelAction<T>(run, (i) => (m.overlay is! TypeMenu || _menuKeys.contains(T)) && (enabled?.call(i) ?? true));

  /// While Codes is open (plan 4 Call 2): the arrows, Enter, Ctrl C, Ctrl
  /// Shift P, Ctrl N and Ctrl M act on codes; clip-only keys fall through.
  Map<Type, Action<Intent>> _codesActions(CodesController k) {
    Action<T> off<T extends Intent>() => _PanelAction<T>((_) {}, (_) => false);
    return {
      MoveIntent: _act<MoveIntent>((i) => k.move(i.delta)),
      PasteIntent: _act<PasteIntent>((i) => k.paste(i.mode), enabled: (_) => widget.searchFocused?.call() ?? true),
      CopyCodeIntent: _act<CopyCodeIntent>((_) => k.copy(),
          enabled: (_) => k.selected != null && !(widget.searchHasSelection?.call() ?? false)),
      PinIntent: _act<PinIntent>((_) => k.togglePin(), enabled: (_) => k.selected != null),
      HotpNextIntent: _act<HotpNextIntent>((_) => k.hotpNext(), enabled: (_) => k.selected?.kind == OtpKind.hotp),
      MergeIntent: _act<MergeIntent>((_) => k.toggleMask()),
      AddCodeIntent: _act<AddCodeIntent>((_) => m.openCodesScreen(PanelScreen.codesAdd)),
      ImportCodesIntent: _act<ImportCodesIntent>((_) => m.openCodesScreen(PanelScreen.codesImport)),
      ManageCodesIntent: _act<ManageCodesIntent>((_) => m.openCodesScreen(PanelScreen.codesManage)),
      ExtendIntent: off<ExtendIntent>(),
      CopyOnlyIntent: off<CopyOnlyIntent>(),
      PickIntent: off<PickIntent>(),
      FavouriteIntent: off<FavouriteIntent>(),
      SendIntent: off<SendIntent>(),
      EditIntent: off<EditIntent>(),
      DeleteIntent: off<DeleteIntent>(),
      OpenIntent: off<OpenIntent>(),
      PaletteIntent: off<PaletteIntent>(),
      TypeMenuIntent: off<TypeMenuIntent>(),
      PreviewIntent: off<PreviewIntent>(),
      RevealIntent: off<RevealIntent>(),
    };
  }

  @override
  Widget build(BuildContext context) {
    final codes = widget.codes;
    final inCodes = codes != null && m.tab == PanelTab.codes;
    return Shortcuts(
      shortcuts: widget.enabled ? panelShortcuts : const {},
      child: Actions(
        actions: {
          if (!inCodes) ...{
            CopyCodeIntent: _PanelAction<CopyCodeIntent>((_) {}, (_) => false),
            HotpNextIntent: _PanelAction<HotpNextIntent>((_) {}, (_) => false),
            AddCodeIntent: _PanelAction<AddCodeIntent>((_) {}, (_) => false),
            ImportCodesIntent: _PanelAction<ImportCodesIntent>((_) {}, (_) => false),
            ManageCodesIntent: _PanelAction<ManageCodesIntent>((_) {}, (_) => false),
          },
          MoveIntent: _act<MoveIntent>((i) => _menu != null ? _menu!.move(i.delta) : m.move(i.delta)),
          ExtendIntent: _act<ExtendIntent>((i) => m.extend(i.delta)),
          PasteIntent: _act<PasteIntent>(
            (i) {
              if (_menu != null) return _menu!.choose();
              if (m.multi) {
                // Paste all, in the order chosen (P04-12 ~).
                if (m.takePasteAll() case final text?) on.pasteText?.call(text, i.mode);
                return;
              }
              final sel = _sel;
              if (sel == null || (i.mode == PasteMode.plainText && !sel.isTextShaped)) return;
              on.paste(sel.id, i.mode);
            },
            // Always handled from the search field, even with nothing to paste:
            // an unhandled Enter makes the Linux text input finish editing
            // and drop focus (I1). Elsewhere Enter presses what has focus.
            enabled: (_) => _menu != null || (widget.searchFocused?.call() ?? true),
          ),
          CopyOnlyIntent: _act<CopyOnlyIntent>((_) {
            final c = _target;
            if (c == null || on.copyOnly == null) return;
            on.copyOnly!(c.id);
            m.showToast('Copied');
          }, enabled: (_) => widget.searchFocused?.call() ?? true),
          PickIntent: _act<PickIntent>((i) => on.paste(m.clips[i.n - 1].id, PasteMode.normal),
              enabled: (i) => i.n <= m.clips.length),
          FavouriteIntent: _act<FavouriteIntent>((_) => _onTarget((c) => m.toggleFavourite(c.id)),
              enabled: (_) => _target != null),
          PinIntent: _act<PinIntent>((_) => _onTarget((c) => m.togglePin(c.id)), enabled: (_) => _target != null),
          SendIntent: _act<SendIntent>(
              (_) => m.multi ? sendChosen(m, on) : _onTarget((c) => sendToPhone(m, on, c.id)),
              enabled: (_) => on.send != null && (_target != null || m.multi)),
          EditIntent: _act<EditIntent>((_) => _onTarget((c) => m.startEdit(c.id)), enabled: (_) => _target != null),
          DeleteIntent: _act<DeleteIntent>(
              (i) => m.multi && m.overlay is! ContextMenu
                  ? m.deleteChosen()
                  : _onTarget((c) => m.delete(c.id, force: i.force)),
              enabled: (_) => (_target != null || m.multi) && (widget.caretAtEnd?.call() ?? true)),
          OpenIntent: _act<OpenIntent>((_) => _onTarget((c) => on.open!(c.id)),
              enabled: (_) =>
                  on.open != null &&
                  const {ContentType.link, ContentType.image, ContentType.file}.contains(_target?.type)),
          MergeIntent: _act<MergeIntent>((_) => m.mergeChosen(), enabled: (_) => m.multi),
          PaletteIntent: _act<PaletteIntent>((_) => m.openOverlay(Palette(clipId: m.selectedId))),
          TypeMenuIntent: _act<TypeMenuIntent>((_) => m.openOverlay(const TypeMenu())),
          SheetIntent: _act<SheetIntent>((_) => m.overlay is Sheet ? m.closeOverlay() : m.openOverlay(const Sheet()),
              enabled: (_) => m.overlay is Sheet || (m.query.isEmpty && m.typeToken == null)),
          SettingsIntent: _act<SettingsIntent>((_) => on.settings!(), enabled: (_) => on.settings != null),
          PreviewIntent: _act<PreviewIntent>((_) => m.openColour(_sel!.id),
              enabled: (i) =>
                  _sel?.type == ContentType.color &&
                  !m.multi &&
                  (i.always || (m.query.isEmpty && m.typeToken == null && (widget.searchFocused?.call() ?? true)))),
          RevealIntent: _act<RevealIntent>((_) => _onTarget((c) => m.toggleReveal(c.id)),
              enabled: (_) => _target != null && isMaskedClip(_target!)),
          IncognitoIntent: _act<IncognitoIntent>((_) => on.incognito!(), enabled: (_) => on.incognito != null),
          EscapeIntent: _act<EscapeIntent>((_) {
            if (m.escape() == EscapeResult.hide) on.hide();
          }),
          RemoveTokenIntent: _act<RemoveTokenIntent>((_) => m.removeLastToken(),
              enabled: (_) => m.query.isEmpty && m.typeToken != null),
          if (inCodes) ..._codesActions(codes),
        },
        child: widget.child,
      ),
    );
  }
}

class _PanelAction<T extends Intent> extends Action<T> {
  _PanelAction(this._run, this._enabled);
  final void Function(T intent) _run;
  final bool Function(T intent) _enabled;

  @override
  bool isEnabled(T intent) => _enabled(intent);

  @override
  Object? invoke(T intent) {
    _run(intent);
    return null;
  }
}
