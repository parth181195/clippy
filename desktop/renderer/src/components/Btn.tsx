import type { ButtonHTMLAttributes, ReactNode } from 'react';
import type { LucideIcon } from 'lucide-react';

export type BtnKind = 'primary' | 'secondary' | 'ghost' | 'danger';

/** v0.4 button: four kinds, optional leading icon and trailing key hint. */
export function Btn({
  kind = 'secondary',
  icon: Icon,
  kbd,
  sm,
  full,
  children,
  className = '',
  type = 'button',
  ...rest
}: {
  kind?: BtnKind;
  icon?: LucideIcon;
  kbd?: string;
  sm?: boolean;
  full?: boolean;
  children?: ReactNode;
} & ButtonHTMLAttributes<HTMLButtonElement>) {
  return (
    <button
      type={type}
      className={`cm-btn cm-btn-${kind} ${sm ? 'cm-btn-sm' : ''} ${full ? 'cm-btn-full' : ''} ${className}`}
      {...rest}
    >
      {Icon && <Icon size={sm ? 13 : 14} strokeWidth={1.8} />}
      {children}
      {kbd && <span className="cm-btn-kbd">{kbd}</span>}
      <style>{css}</style>
    </button>
  );
}

const css = `
  .cm-btn {
    display: inline-flex; align-items: center; justify-content: center; gap: 7px;
    height: 34px; padding: 0 14px; border-radius: 9px; box-sizing: border-box;
    font-family: var(--cm-font); font-size: 13px; font-weight: 500;
    white-space: nowrap; flex-shrink: 0; cursor: pointer;
    border: 1px solid transparent;
    transition: background var(--cm-transition), border-color var(--cm-transition), filter var(--cm-transition);
  }
  .cm-btn-sm { height: 28px; padding: 0 10px; font-size: 12px; }
  .cm-btn-full { width: 100%; }
  .cm-btn:focus-visible { outline: none; box-shadow: var(--cm-ring); }
  .cm-btn:disabled { opacity: .4; cursor: default; }
  /* Border uses accent ink so a Bone primary still reads on light. */
  .cm-btn-primary { background: var(--cm-accent); border-color: var(--cm-acc-ink); color: var(--cm-on-acc); font-weight: 600; }
  .cm-btn-primary:hover:not(:disabled) { filter: brightness(1.08); }
  .cm-btn-secondary { background: var(--cm-surface-raised); border-color: var(--cm-border-strong); color: var(--cm-text); }
  .cm-btn-secondary:hover:not(:disabled) { border-color: var(--cm-text-tertiary); }
  .cm-btn-ghost { background: transparent; color: var(--cm-text-secondary); }
  .cm-btn-ghost:hover:not(:disabled) { background: var(--cm-surface-raised); color: var(--cm-text); }
  .cm-btn-danger {
    background: transparent; color: var(--cm-warn-text);
    border-color: color-mix(in srgb, var(--cm-warn) 47%, transparent);
  }
  .cm-btn-danger:hover:not(:disabled) { background: color-mix(in srgb, var(--cm-warn) 14%, transparent); }
  .cm-btn-kbd { font-family: var(--cm-mono); font-size: 10.5px; font-weight: 500; opacity: .72; margin-left: 2px; }
`;
