import 'package:flutter/material.dart';

import '../data/clip.dart';
import '../ui/glyphs.dart';
import '../ui/primitives.dart';
import '../ui/tokens.dart';
import 'panel_callbacks.dart';
import 'panel_model.dart';

/// A type's name in a token and in the Ctrl+P menu.
String typeName(ContentType t) => switch (t) {
      ContentType.text => 'Text',
      ContentType.image => 'Image',
      ContentType.link => 'Link',
      ContentType.code => 'Code',
      ContentType.color => 'Colour',
      ContentType.emoji => 'Emoji',
      ContentType.file => 'File',
    };

String _noun(ContentType t, int n) => switch (t) {
      ContentType.text => n == 1 ? 'text clip' : 'text clips',
      ContentType.image => n == 1 ? 'image' : 'images',
      ContentType.link => n == 1 ? 'link' : 'links',
      ContentType.code => n == 1 ? 'code clip' : 'code clips',
      ContentType.color => n == 1 ? 'colour' : 'colours',
      ContentType.emoji => 'emoji',
      ContentType.file => n == 1 ? 'file' : 'files',
    };

/// The search placeholder carries the count (P02-10 changed on purpose,
/// plan 2a Call 20).
String placeholderFor(PanelModel m) {
  if (m.tab == PanelTab.favourites) return 'Search favourites…';
  if (m.tab == PanelTab.codes) return 'Search codes…'; // the query filters codes there
  final t = m.typeToken, n = m.tokenCount;
  if (t != null) return 'Search $n ${_noun(t, n)}…';
  if (m.dateToken != null) return 'Search $n ${n == 1 ? 'clip' : 'clips'}…';
  if (n == 0) return 'Search clips…'; // S8
  return 'Search $n ${n == 1 ? 'clip' : 'clips'}…';
}

/// The strip header (design extract §3.1): search with its token, the All /
/// Favourites tabs (Codes arrives with M4), then incognito and settings.
class Header extends StatelessWidget {
  const Header({super.key, required this.model, required this.on, required this.search, required this.focus,
      this.readOnly = false, this.vertical = false, this.incognito = false});

  /// Capture is paused: the incognito button becomes the pill (X§3.1).
  final bool incognito;

  /// Docked left or right: search, then the tabs and icons, in two 44 h
  /// rows (X§3.12).
  final bool vertical;

  final PanelModel model;
  final PanelCallbacks on;
  final TextEditingController search;
  final FocusNode focus;

  /// While editing, typing goes to the editor (plan 2a Task 9).
  final bool readOnly;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    final token = model.typeToken, date = model.dateToken;
    final tabH = vertical ? 44.0 : 56.0;
    final search = <Widget>[
        GlyphIcon(Glyph.search, size: 20, color: c.ink(c.t3)),
        SizedBox(width: vertical ? 12 : 14),
        if (token != null) ...[
          _Token(label: 'type', value: typeName(token), onRemove: () => model.setType(null)),
          const SizedBox(width: 12),
        ],
        if (date != null) ...[
          _Token(key: const ValueKey('date-token'), label: 'date', value: date.label, onRemove: () => model.setDate(null)),
          const SizedBox(width: 12),
        ],
        Expanded(
          child: TextField(
            controller: this.search,
            focusNode: focus,
            autofocus: true,
            readOnly: readOnly,
            onChanged: model.setQuery,
            // On Linux a mouse-down anywhere else unfocuses a field, and an
            // unhandled Enter "completes" it; the search field must keep
            // focus through both, or the keys stop (final review C1, I1).
            onTapOutside: (_) {},
            onEditingComplete: () {},
            style: ClippyText.sans(20, color: c.fg),
            cursorColor: c.ring,
            cursorWidth: 2,
            cursorHeight: 24,
            // The placeholder starts just past the caret (X§3.1).
            decoration: InputDecoration.collapsed(hintText: null).copyWith(
              hint: Padding(
                padding: const EdgeInsets.only(left: 4),
                child: Text(placeholderFor(model), maxLines: 1, style: ClippyText.sans(20, color: c.ink(c.t3))),
              ),
            ),
          ),
        ),
    ];
    final tabs = <Widget>[
        _Tab(key: const ValueKey('tab-all'), label: 'All', selected: model.tab == PanelTab.all, height: tabH,
            onTap: () => model.setTab(PanelTab.all)),
        const SizedBox(width: 22),
        _Tab(key: const ValueKey('tab-favourites'), label: 'Favourites', selected: model.tab == PanelTab.favourites,
            height: tabH, onTap: () => model.setTab(PanelTab.favourites)),
        if (model.hasCodes) ...[
          const SizedBox(width: 22),
          _Tab(key: const ValueKey('tab-codes'), label: 'Codes', selected: model.tab == PanelTab.codes, height: tabH,
              onTap: () => model.setTab(PanelTab.codes)),
        ],
    ];
    final icons = <Widget>[
          if (on.incognito != null)
            incognito
                ? _IncognitoPill(onPressed: on.incognito!)
                : IconBtn(Glyph.incog, tooltip: 'Incognito', keys: 'Ctrl Shift I', onPressed: on.incognito),
          if (on.settings != null) IconBtn(Glyph.settings, tooltip: 'Settings', keys: 'Ctrl ,', onPressed: on.settings),
    ];
    if (vertical) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 12, 0),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          SizedBox(key: const ValueKey('header-search-row'), height: 44, child: Row(children: search)),
          SizedBox(
            key: const ValueKey('header-tabs-row'),
            height: 44,
            child: Row(children: [...tabs, const Spacer(), ...icons]),
          ),
        ]),
      );
    }
    return Container(
      height: 56,
      padding: const EdgeInsets.only(left: 20, right: 12),
      child: Row(children: [
        ...search,
        const SizedBox(width: 12),
        ...tabs,
        if (icons.isNotEmpty) ...[
          Container(width: 1, height: 20, margin: const EdgeInsets.symmetric(horizontal: 18), color: c.ink(c.hl)),
          ...icons,
        ],
      ]),
    );
  }
}

class _Token extends StatelessWidget {
  const _Token({super.key, required this.label, required this.value, required this.onRemove});
  final String label, value;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    return Container(
      height: 28,
      padding: const EdgeInsets.only(left: 9, right: 6),
      decoration: BoxDecoration(color: c.ink(0.12), borderRadius: BorderRadius.circular(4)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Text(label, style: ClippyText.sans(14, color: c.ink(c.t3))),
        const SizedBox(width: 6),
        Text(value, style: ClippyText.sans(14, weight: FontWeight.w500, color: c.fg)),
        const SizedBox(width: 6),
        Pressable(
          key: const ValueKey('token-remove'),
          onPressed: onRemove,
          builder: (context, hover) => GlyphIcon(Glyph.x, size: 12, color: hover ? c.fg : c.ink(c.t3)),
        ),
      ]),
    );
  }
}

class _Tab extends StatelessWidget {
  const _Tab({super.key, required this.label, required this.selected, required this.onTap, this.height = 56});
  final String label;
  final double height;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    return Pressable(
      onPressed: onTap,
      builder: (context, hover) => SizedBox(
        height: height,
        child: Stack(alignment: Alignment.center, children: [
          Text(label,
              style: ClippyText.sans(14,
                  weight: selected ? FontWeight.w500 : FontWeight.w400, color: selected || hover ? c.fg : c.ink(c.t2))),
          if (selected)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(key: const ValueKey('tab-underline'), height: 2, color: c.ring),
            ),
        ]),
      ),
    );
  }
}

/// Incognito on (X§3.1): a 32 h pill in the warning hue at 16%.
class _IncognitoPill extends StatelessWidget {
  const _IncognitoPill({required this.onPressed});
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final c = ClippyColors.of(context);
    return KeyTooltip(
      label: 'Resume capture',
      keys: 'Ctrl Shift I',
      child: Pressable(
        key: const ValueKey('incognito-pill'),
        onPressed: onPressed,
        builder: (context, hover) => Container(
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(color: c.warn.withValues(alpha: hover ? 0.24 : 0.16), borderRadius: BorderRadius.circular(4)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            GlyphIcon(Glyph.incog, size: 16, color: c.warnt),
            const SizedBox(width: 6),
            Text('Incognito', style: ClippyText.sans(13, color: c.warnt)),
          ]),
        ),
      ),
    );
  }
}
