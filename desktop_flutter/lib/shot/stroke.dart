import 'dart:typed_data';
import 'dart:ui' show Color;

enum ShotTool { pen, highlighter }

/// Red, yellow, green, blue (the spike's, plan 6 Call 5).
const shotColours = [Color(0xFFFF453A), Color(0xFFFFD60A), Color(0xFF32D74B), Color(0xFF0A84FF)];

/// The highlighter's alpha, on both sides (kHighlighterAlpha in shot_channel.cc).
const highlighterAlpha = 0.38;

/// One mark, in image pixels: x0, y0, x1, y1, … (plan 6 Call 4).
class ShotStroke {
  const ShotStroke({required this.tool, required this.colour, required this.width, required this.points});
  final ShotTool tool;
  final Color colour;
  final double width;
  final Float32List points;

  Map<String, Object> toWire() => {'tool': tool.index, 'argb': colour.toARGB32(), 'width': width, 'points': points};
}
