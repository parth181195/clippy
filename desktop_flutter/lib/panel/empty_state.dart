import 'package:flutter/material.dart';

import '../data/clip.dart' show DateToken;
import '../ui/primitives.dart';
import '../ui/tokens.dart';
import 'header.dart' show typeName;
import 'panel_callbacks.dart';
import 'panel_model.dart';

/// "Ctrl+Alt+Shift+V" as the designs write a chord: "Ctrl Alt Shift V".
String chordText(String chord) => chord.replaceAll('+', ' ');

/// What the strip shows with nothing to list (design extract §3.7, P14-10,
/// P14-11): first run, no matches, no favourites, nothing of this type.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.model, required this.on, required this.panelChord});

  final PanelModel model;
  final PanelCallbacks on;
  final String panelChord;

  @override
  Widget build(BuildContext context) {
    final m = model;
    final token = m.typeToken, date = m.dateToken;
    final (String title, String body, (String, String, VoidCallback)? button) = switch (()) {
      _ when m.query.isNotEmpty => (
          'No matches for “${m.query}”',
          switch ((token, date)) {
            (null, null) => 'Try a shorter word.',
            (final t?, null) => 'Try a shorter word, or remove the ${typeName(t)} filter.',
            (null, _?) => 'Try a shorter word, or remove the date filter.',
            _ => 'Try a shorter word, or remove a filter.',
          },
          ('Clear search', 'Esc', () => m.setQuery('')),
        ),
      _ when m.tab == PanelTab.favourites => (
          'No favourites yet',
          'Select a clip and press Ctrl S to keep it here.',
          ('Show all clips', 'Alt', () => m.setTab(PanelTab.all)),
        ),
      // Backspace takes the date token first, so the button does too.
      _ when date != null => (
          '${token == null ? 'Nothing' : 'No ${_plural(typeName(token))}'} ${_when(date)}',
          'Try a longer stretch of time, or remove the date filter.',
          ('Remove the date filter', 'Backspace', () => m.setDate(null)),
        ),
      _ when token != null => (
          'No ${_plural(typeName(token))} yet',
          'Copy one and it appears here.',
          ('Remove the ${typeName(token)} filter', 'Backspace', () => m.setType(null)),
        ),
      _ => (
          'Nothing copied yet',
          'Copy anything, whether text, a link or a screenshot, and it appears here. '
              'Open Clippy any time with ${chordText(panelChord)}.',
          on.pair == null ? null : ('Pair a phone', 'to sync clips both ways', on.pair!),
        ),
    };
    final c = ClippyColors.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(title, textAlign: TextAlign.center, style: ClippyText.sans(18, weight: FontWeight.w600, color: c.fg)),
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Text(body, textAlign: TextAlign.center, style: ClippyText.sans(14, height: 21, color: c.ink(c.t2))),
          ),
          if (button != null) ...[
            const SizedBox(height: 16),
            Pressable(
              onPressed: button.$3,
              builder: (context, hover) => Container(
                height: 28,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(color: c.ink(hover ? 0.12 : 0.08), borderRadius: BorderRadius.circular(4)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text(button.$1, style: ClippyText.sans(13, color: c.fg)),
                  const SizedBox(width: 8),
                  Text(button.$2, style: ClippyText.sans(12, color: c.ink(c.t3))),
                ]),
              ),
            ),
          ],
        ]),
      ),
    );
  }

  static String _plural(String name) => switch (name) {
        'Text' => 'text clips',
        'Code' => 'code clips',
        'Emoji' => 'emoji',
        _ => '${name.toLowerCase()}s',
      };

  static String _when(DateToken d) => switch (d) {
        DateToken.today => 'from today',
        DateToken.yesterday => 'from yesterday',
        DateToken.week => 'in the last 7 days',
        DateToken.month => 'in the last 30 days',
      };
}
