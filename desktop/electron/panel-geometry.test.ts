import { describe, expect, it } from 'vitest';
import { monitorRectFromReply, panelBounds, pickDisplay } from './panel-geometry';

// The loop's layout: a 2560x1440 primary with a 1920x1080 to its right.
const big = { id: 1, bounds: { x: 0, y: 0, width: 2560, height: 1440 } };
const side = { id: 2, bounds: { x: 2560, y: 0, width: 1920, height: 1080 } };
const displays = [big, side];

describe('panelBounds', () => {
  it('docks to each edge of a display at the origin', () => {
    const b = big.bounds;
    expect(panelBounds('bottom', b)).toEqual({ x: 0, y: 1060, width: 2560, height: 380 });
    expect(panelBounds('top', b)).toEqual({ x: 0, y: 0, width: 2560, height: 380 });
    expect(panelBounds('left', b)).toEqual({ x: 0, y: 0, width: 420, height: 1440 });
    expect(panelBounds('right', b)).toEqual({ x: 2140, y: 0, width: 420, height: 1440 });
  });

  it('docks to each edge of an offset display, sized to it', () => {
    const b = side.bounds;
    expect(panelBounds('bottom', b)).toEqual({ x: 2560, y: 700, width: 1920, height: 380 });
    expect(panelBounds('top', b)).toEqual({ x: 2560, y: 0, width: 1920, height: 380 });
    expect(panelBounds('left', b)).toEqual({ x: 2560, y: 0, width: 420, height: 1080 });
    expect(panelBounds('right', b)).toEqual({ x: 4060, y: 0, width: 420, height: 1080 });
  });

  it('handles a display above-left of the primary (negative origin)', () => {
    expect(panelBounds('bottom', { x: -1920, y: -1080, width: 1920, height: 1080 }))
      .toEqual({ x: -1920, y: -380, width: 1920, height: 380 });
  });

  it('treats an unknown position as bottom', () => {
    expect(panelBounds('sideways', side.bounds)).toEqual(panelBounds('bottom', side.bounds));
  });
});

describe('pickDisplay', () => {
  it("uses the shell's monitor when it has one", () => {
    expect(pickDisplay(displays, big, { shellMonitor: side.bounds })).toEqual({ display: side, source: 'shell' });
    expect(pickDisplay(displays, big, { shellMonitor: big.bounds })).toEqual({ display: big, source: 'shell' });
  });

  // XWayland's cursor point is stale while the pointer is over Wayland windows.
  it('prefers the shell over a stale cursor point', () => {
    const r = pickDisplay(displays, big, { shellMonitor: side.bounds, cursor: { x: 100, y: 100 } });
    expect(r).toEqual({ display: side, source: 'shell' });
  });

  it('matches the nearest centre when the rectangles differ slightly', () => {
    const r = pickDisplay(displays, big, { shellMonitor: { x: 2550, y: 4, width: 1930, height: 1070 } });
    expect(r.display).toBe(side);
  });

  it('falls back to the display containing the cursor', () => {
    expect(pickDisplay(displays, big, { shellMonitor: null, cursor: { x: 3000, y: 500 } }))
      .toEqual({ display: side, source: 'cursor' });
    expect(pickDisplay(displays, side, { cursor: { x: 10, y: 1400 } }))
      .toEqual({ display: big, source: 'cursor' });
  });

  it('takes the nearest display when the cursor is in no display', () => {
    // Below the 1080-high side monitor, but within the 1440-high primary's rows.
    expect(pickDisplay(displays, big, { cursor: { x: 4000, y: 1300 } }).display).toBe(side);
    expect(pickDisplay(displays, side, { cursor: { x: -50, y: 20 } }).display).toBe(big);
  });

  it('falls back to the primary with no hints', () => {
    expect(pickDisplay(displays, side, {})).toEqual({ display: side, source: 'primary' });
    expect(pickDisplay(displays, big, { cursor: { x: NaN, y: 0 } })).toEqual({ display: big, source: 'primary' });
  });

  it('returns the primary when there are no displays', () => {
    expect(pickDisplay([], big, { shellMonitor: side.bounds })).toEqual({ display: big, source: 'primary' });
  });
});

describe('monitorRectFromReply', () => {
  it('reads an (iiii) reply', () => {
    expect(monitorRectFromReply('iiii', [2560, 0, 1920, 1080])).toEqual({ x: 2560, y: 0, width: 1920, height: 1080 });
    expect(monitorRectFromReply('iiii', [-1920, -1080, 1920, 1080])).toEqual({ x: -1920, y: -1080, width: 1920, height: 1080 });
  });

  it('rejects anything else', () => {
    expect(monitorRectFromReply('', [])).toBeNull();
    expect(monitorRectFromReply(undefined, undefined)).toBeNull();
    expect(monitorRectFromReply('(iiii)', [0, 0, 1, 1])).toBeNull();
    expect(monitorRectFromReply('iiii', [0, 0, 1920])).toBeNull();
    expect(monitorRectFromReply('iiii', [0, 0, 0, 1080])).toBeNull();
    expect(monitorRectFromReply('iiii', [0, 0, 1920, -1])).toBeNull();
    expect(monitorRectFromReply('iiii', [0, 0, 1.5, 1080])).toBeNull();
    expect(monitorRectFromReply('iiii', ['0', 0, 1920, 1080])).toBeNull();
  });
});
