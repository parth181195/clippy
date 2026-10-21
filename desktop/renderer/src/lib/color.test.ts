import { describe, expect, it } from 'vitest';
import { contrast, formats, grade, hslToRgb, parseHex, rgbToHsl, rgbToOklch, shades } from './color';

describe('color', () => {
  it('parses 3- and 6-digit hex', () => {
    expect(parseHex('#E95678')).toEqual([233, 86, 120]);
    expect(parseHex('fff')).toEqual([255, 255, 255]);
    expect(parseHex('nope')).toBeNull();
  });

  it('round-trips HSL', () => {
    expect(rgbToHsl([233, 86, 120])).toEqual([346, 77, 63]);
    const back = hslToRgb(346, 77, 63);
    back.forEach((v, i) => expect(Math.abs(v - [233, 86, 120][i])).toBeLessThanOrEqual(2));
  });

  it('matches reference OKLCH values', () => {
    // Reference values from the CSS Color 4 spec's sample conversions / colorjs.io.
    const [L, C, h] = rgbToOklch([255, 0, 0]);
    expect(L).toBeCloseTo(0.628, 3);
    expect(C).toBeCloseTo(0.2577, 3);
    expect(h).toBeCloseTo(29.23, 1);
    const [Lw, Cw] = rgbToOklch([255, 255, 255]);
    expect(Lw).toBeCloseTo(1, 3);
    expect(Cw).toBeLessThan(1e-4);
  });

  it('computes WCAG contrast', () => {
    expect(contrast([0, 0, 0], [255, 255, 255])).toBeCloseTo(21, 5);
    expect(contrast([233, 86, 120], [255, 255, 255])).toBeCloseTo(3.47, 1);
    expect(grade(21)).toBe('AAA');
    expect(grade(4.6)).toBe('AA');
    expect(grade(3.2)).toBe('AA large');
    expect(grade(2)).toBe('Fail');
  });

  it('formats and shades include the colour itself', () => {
    expect(formats([233, 86, 120]).map(([k]) => k)).toEqual(['HEX', 'RGB', 'HSL', 'OKLCH']);
    const sh = shades([233, 86, 120]);
    expect(sh).toHaveLength(9);
    expect(sh.filter((s) => s.self)).toEqual([{ hex: '#E95678', self: true }]);
  });
});
