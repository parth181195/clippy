/**
 * Where the panel opens: the display the pointer is on, sized to that display.
 * Pure (no electron import) so it unit-tests without mocks; main.ts feeds it
 * Electron's displays plus whatever pointer hints the platform can give.
 */

export interface Rect { x: number; y: number; width: number; height: number }
export interface Point { x: number; y: number }
export interface DisplayLike { id: number; bounds: Rect }

/** Height of the top/bottom strip and width of the left/right column. */
export const PANEL_STRIP_HEIGHT = 380;
export const PANEL_COLUMN_WIDTH = 420;

/** Panel geometry per docking edge of display bounds `b`: full-width strips top/bottom, 420 px columns left/right. */
export function panelBounds(position: string, b: Rect): Rect {
  const V = PANEL_COLUMN_WIDTH;
  const H = PANEL_STRIP_HEIGHT;
  switch (position) {
    case 'top': return { x: b.x, y: b.y, width: b.width, height: H };
    case 'left': return { x: b.x, y: b.y, width: V, height: b.height };
    case 'right': return { x: b.x + b.width - V, y: b.y, width: V, height: b.height };
    default: return { x: b.x, y: b.y + b.height - H, width: b.width, height: H };
  }
}

/** Which hint decided the display, for the log. */
export type DisplaySource = 'shell' | 'cursor' | 'primary';

export interface PointerHints {
  /** Monitor under the pointer as the OS shell reports it (GNOME extension). */
  shellMonitor?: Rect | null;
  /** Electron's cursor point. Stale under XWayland while the pointer is over Wayland windows. */
  cursor?: Point | null;
}

const sq = (n: number) => n * n;

/** Squared distance from `p` to the nearest point of `r` (0 inside it). */
function distanceToRect(p: Point, r: Rect): number {
  const dx = Math.max(r.x - p.x, 0, p.x - (r.x + r.width));
  const dy = Math.max(r.y - p.y, 0, p.y - (r.y + r.height));
  return sq(dx) + sq(dy);
}

function nearest<D>(items: D[], score: (d: D) => number): D {
  let best = items[0];
  let bestScore = score(best);
  for (const d of items.slice(1)) {
    const s = score(d);
    if (s < bestScore) { best = d; bestScore = s; }
  }
  return best;
}

/**
 * Pick the display the panel opens on:
 *  1. the shell's monitor rectangle: the display whose centre is nearest its centre
 *     (nearest rather than equal, in case the shell and XWayland disagree slightly);
 *  2. the cursor point: the display containing it, else the nearest one;
 *  3. the primary display.
 */
export function pickDisplay<D extends DisplayLike>(
  displays: D[],
  primary: D,
  hints: PointerHints,
): { display: D; source: DisplaySource } {
  if (displays.length === 0) return { display: primary, source: 'primary' };
  const m = hints.shellMonitor;
  if (m) {
    const c = { x: m.x + m.width / 2, y: m.y + m.height / 2 };
    const display = nearest(displays, (d) =>
      sq(d.bounds.x + d.bounds.width / 2 - c.x) + sq(d.bounds.y + d.bounds.height / 2 - c.y));
    return { display, source: 'shell' };
  }
  const p = hints.cursor;
  if (p && Number.isFinite(p.x) && Number.isFinite(p.y)) {
    return { display: nearest(displays, (d) => distanceToRect(p, d.bounds)), source: 'cursor' };
  }
  return { display: primary, source: 'primary' };
}

/** The extension's `PointerMonitor() → (iiii)` reply as a Rect, or null if it isn't one. */
export function monitorRectFromReply(signature: string | undefined, body: unknown): Rect | null {
  if (signature !== 'iiii' || !Array.isArray(body) || body.length !== 4) return null;
  if (!body.every((n) => typeof n === 'number' && Number.isInteger(n))) return null;
  const [x, y, width, height] = body as number[];
  if (width <= 0 || height <= 0) return null;
  return { x, y, width, height };
}
