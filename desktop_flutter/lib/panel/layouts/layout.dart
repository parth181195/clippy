import '../../data/settings.dart';

/// Panel v2's layouts (design extract §3.2, §3.3, §3.12).
enum PanelLayout { cards, mosaic, sectioned, spotlight, vertical }

/// The layout the panel uses: the chosen one, or the column whenever it's
/// docked left or right (P03-09; plan 2b Call 9). [docked] is where the
/// window was placed when it was last shown: a new position applies when the
/// panel next opens (P03-19), so until then the panel keeps its shape.
PanelLayout layoutFor(Settings s, {String? docked}) {
  final at = docked ?? s.panelPosition;
  if (at == 'left' || at == 'right') return PanelLayout.vertical;
  return switch (s.layout) {
    'mosaic' => PanelLayout.mosaic,
    'sectioned' => PanelLayout.sectioned,
    'spotlight' => PanelLayout.spotlight,
    _ => PanelLayout.cards,
  };
}

/// Density (P03-15; plan 2b Call 5): card widths and list rows.
enum Density { compact, comfortable, spacious }

Density densityFrom(String s) => switch (s) {
      'compact' => Density.compact,
      'spacious' => Density.spacious,
      _ => Density.comfortable,
    };

double densityScale(Density d) => switch (d) {
      Density.compact => 0.88,
      Density.comfortable => 1.0,
      Density.spacious => 1.12,
    };

double listRowHeight(Density d) => switch (d) {
      Density.compact => 28,
      Density.comfortable => 32,
      Density.spacious => 40,
    };
