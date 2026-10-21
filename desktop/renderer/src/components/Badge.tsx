import { Shield } from 'lucide-react';

/** Content-type pill. `label` overrides the text (e.g. a code clip's language). 2FA carries a shield. */
export function Badge({ type, label }: { type: string; label?: string }) {
  return (
    <span
      className="cm-badge"
      style={{ background: `var(--badge-${type}-bg, var(--badge-text-bg))`, color: `var(--badge-${type}-fg, var(--badge-text-fg))` }}
    >
      {type === '2fa' && <Shield size={10} strokeWidth={2.4} />}
      {label ?? (type === '2fa' ? '2FA' : type)}
      <style>{css}</style>
    </span>
  );
}

/** Rounded-square initial in a brand colour — favicon/app-icon fallback. */
export function Monogram({ name, color, size = 36 }: { name: string; color: string; size?: number }) {
  return (
    <span
      className="cm-monogram"
      style={{ width: size, height: size, borderRadius: size * 0.26, background: color, fontSize: size * 0.42 }}
      aria-hidden
    >
      {(name.trim()[0] ?? '?').toUpperCase()}
      <style>{css}</style>
    </span>
  );
}

const css = `
  .cm-badge {
    display: inline-flex; align-items: center; gap: 4px; flex-shrink: 0;
    height: 18px; padding: 0 6px; border-radius: 5px; box-sizing: border-box;
    font-family: var(--cm-font); font-size: 10px; font-weight: 600; line-height: 1;
    letter-spacing: .5px; text-transform: uppercase; white-space: nowrap;
  }
  .cm-monogram {
    display: inline-flex; align-items: center; justify-content: center; flex-shrink: 0;
    color: #fff; font-family: var(--cm-font); font-weight: 700; line-height: 1;
    box-shadow: inset 0 -2px 0 rgba(0,0,0,.18);
  }
`;
