import 'dart:math' as math;
import 'dart:ui';

/// OKLCH, as CSS Color 4 and Chromium do it: enough for the v2 band colour,
/// `color-mix(in oklch, <app> 36%, <card>)` (design extract §3.2.1), checked
/// against Chromium in test/ui/oklch_test.dart.

/// A hue is "powerless" below this chroma: the mix then takes the other
/// colour's hue, as Chromium does for near-greys like the card `#0D0D10`
/// (chroma ≈ 0.006). Chromium keeps the hue of `#3A3A55` (≈ 0.046).
const _achromatic = 0.02;

typedef Oklch = ({double l, double c, double? h});

double _lin(double v) => v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
double _gam(double v) => v <= 0.0031308 ? 12.92 * v : 1.055 * math.pow(v, 1 / 2.4) - 0.055;
double _cbrt(double v) => v < 0 ? -math.pow(-v, 1 / 3).toDouble() : math.pow(v, 1 / 3).toDouble();

Oklch toOklch(Color c) {
  final r = _lin(c.r), g = _lin(c.g), b = _lin(c.b);
  final l = _cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
  final m = _cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
  final s = _cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
  final ll = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s;
  final a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s;
  final bb = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s;
  final chroma = math.sqrt(a * a + bb * bb);
  final hue = chroma < _achromatic ? null : (math.atan2(bb, a) * 180 / math.pi) % 360;
  return (l: ll, c: chroma, h: hue);
}

/// sRGB for an OKLCH colour, channels clipped to the gamut. A null hue is 0.
Color fromOklch(double l, double c, double? h) {
  final rad = (h ?? 0) * math.pi / 180;
  final a = c * math.cos(rad), b = c * math.sin(rad);
  final l_ = l + 0.3963377774 * a + 0.2158037573 * b;
  final m_ = l - 0.1055613458 * a - 0.0638541728 * b;
  final s_ = l - 0.0894841775 * a - 1.2914855480 * b;
  final ll = l_ * l_ * l_, mm = m_ * m_ * m_, ss = s_ * s_ * s_;
  double ch(double v) => _gam(v.clamp(0.0, 1.0)).clamp(0.0, 1.0);
  return Color.from(
    alpha: 1,
    red: ch(4.0767416621 * ll - 3.3077115913 * mm + 0.2309699292 * ss),
    green: ch(-1.2684380046 * ll + 2.6097574011 * mm - 0.3413193965 * ss),
    blue: ch(-0.0041960863 * ll - 0.7034186147 * mm + 1.7076147010 * ss),
  );
}

/// CSS `color-mix(in oklch, a <amountOfA>, b)`: shorter hue arc; a
/// powerless hue takes the other colour's.
Color mixOklch(Color a, Color b, double amountOfA) {
  final x = toOklch(a), y = toOklch(b);
  final t = amountOfA, u = 1 - amountOfA;
  double? hue;
  if (x.h != null && y.h != null) {
    var d = y.h! - x.h!;
    if (d > 180) d -= 360;
    if (d < -180) d += 360;
    hue = (x.h! + d * u) % 360;
  } else {
    hue = x.h ?? y.h;
  }
  return fromOklch(x.l * t + y.l * u, x.c * t + y.c * u, hue);
}
