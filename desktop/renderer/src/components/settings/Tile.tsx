import type { CSSProperties, ReactNode } from 'react';
import type { LucideIcon } from 'lucide-react';

/** Section heading: title, one-line description, optional right-aligned slot. */
export function SetTitle({ title, desc, right }: { title: string; desc?: ReactNode; right?: ReactNode }) {
  return (
    <div className="set-title">
      <span className="t">{title}</span>
      {desc && <span className="d">{desc}</span>}
      <span className="grow" />
      {right}
      <style>{css}</style>
    </div>
  );
}

/**
 * Settings tile: label + hint beside its control (no more toggles stranded at
 * the far edge of a 2560 px strip). With children, the tile stacks: header row
 * (label, hint, control) then the children below.
 */
export function Tile({
  label, hint, control, icon: Icon, span, tone, focus, children, style,
}: {
  label: ReactNode;
  hint?: ReactNode;
  control?: ReactNode;
  icon?: LucideIcon;
  span?: number;
  tone?: 'warn';
  focus?: boolean;
  children?: ReactNode;
  style?: CSSProperties;
}) {
  return (
    <div
      className={`tile ${children ? 'stack' : ''} ${tone === 'warn' ? 'warn' : ''} ${focus ? 'focus' : ''}`}
      style={{ gridColumn: span ? `span ${span}` : undefined, ...style }}
    >
      <div className="tile-head">
        {Icon && <span className="tile-ic"><Icon size={14} strokeWidth={1.6} /></span>}
        <div className="tile-txt">
          <div className="tile-label">{label}</div>
          {hint && <div className="tile-hint">{hint}</div>}
        </div>
        {control}
      </div>
      {children}
      <style>{css}</style>
    </div>
  );
}

/** Auto-filling tile grid; `min` is the narrowest a tile may get. */
export const tileGrid = (min = 340): CSSProperties => ({
  display: 'grid', gridTemplateColumns: `repeat(auto-fill, minmax(${min}px, 1fr))`, gap: 10,
});

const css = `
  .set-title { display: flex; align-items: baseline; gap: 14px; margin-bottom: 12px; min-width: 0; }
  .set-title .t { font-size: 16px; font-weight: 600; letter-spacing: -.2px; white-space: nowrap; }
  .set-title .d { font-size: 12.5px; color: var(--cm-text-secondary); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .set-title .grow { flex: 1; }
  .tile { display: flex; flex-direction: column; gap: 10px; padding: 11px 14px; border-radius: 12px; box-sizing: border-box; min-width: 0;
    background: var(--cm-surface); border: 1px solid var(--cm-border-subtle);
    transition: border-color var(--cm-transition), box-shadow var(--cm-transition); }
  :root[data-theme='light'] .tile { background: #fff; }
  .tile.warn { border-color: color-mix(in srgb, var(--cm-warn) 40%, transparent); }
  .tile.focus, .tile:focus-within { border-color: var(--cm-acc-ink); box-shadow: 0 0 0 3px color-mix(in srgb, var(--cm-accent) 15%, transparent); }
  .tile-head { display: flex; align-items: center; gap: 10px; min-width: 0; }
  .tile.stack .tile-head { flex: none; }
  .tile-ic { width: 28px; height: 28px; border-radius: 7px; flex-shrink: 0; display: flex; align-items: center; justify-content: center;
    background: var(--cm-surface-raised); color: var(--cm-text-secondary); }
  .tile-txt { flex: 1; min-width: 0; }
  .tile-label { font-size: 13px; font-weight: 500; color: var(--cm-text); }
  .tile-hint { font-size: 11.5px; line-height: 1.35; color: var(--cm-text-secondary); margin-top: 2px; }
  .tile.warn .tile-hint { color: var(--cm-warn-text); }
`;
