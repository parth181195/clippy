import type { ButtonHTMLAttributes } from 'react';
import type { LucideIcon } from 'lucide-react';

/** 32×32 header icon button. `active` tints with the accent ink, `warn` with the warn colour. */
export function IconBtn({
  icon: Icon,
  active,
  warn,
  label,
  ...rest
}: {
  icon: LucideIcon;
  active?: boolean;
  warn?: boolean;
  label: string;
} & ButtonHTMLAttributes<HTMLButtonElement>) {
  return (
    <button
      type="button"
      className={`cm-iconbtn ${active ? 'active' : ''} ${warn ? 'warn' : ''}`}
      aria-label={label}
      title={label}
      {...rest}
    >
      <Icon size={17} strokeWidth={1.6} />
      <style>{css}</style>
    </button>
  );
}

const css = `
  .cm-iconbtn {
    width: 32px; height: 32px; border-radius: 8px; flex-shrink: 0;
    display: inline-flex; align-items: center; justify-content: center;
    background: transparent; border: none; cursor: pointer;
    color: var(--cm-text-secondary);
    transition: background var(--cm-transition), color var(--cm-transition);
  }
  .cm-iconbtn:hover { background: var(--cm-surface-raised); color: var(--cm-text); }
  .cm-iconbtn:focus-visible { outline: none; box-shadow: var(--cm-ring); }
  .cm-iconbtn.active { color: var(--cm-acc-ink); background: color-mix(in srgb, var(--cm-accent) 11%, transparent); }
  .cm-iconbtn.warn { color: var(--cm-warn-text); background: color-mix(in srgb, var(--cm-warn) 13%, transparent); }
`;
