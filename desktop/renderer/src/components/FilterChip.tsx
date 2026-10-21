import type { ReactNode } from 'react';

export function FilterChip({
  label,
  active = false,
  icon,
  count = null,
  onClick,
}: {
  label: string;
  active?: boolean;
  icon?: ReactNode;
  count?: number | null;
  onClick: () => void;
}) {
  return (
    <button className={`chip ${active ? 'active' : ''}`} onClick={onClick} type="button">
      {icon && <span className="icon">{icon}</span>}
      <span>{label}</span>
      {count != null && <span className="count">{count}</span>}
      <style>{chipCss}</style>
    </button>
  );
}

const chipCss = `
  .chip {
    display: inline-flex; align-items: center; gap: 6px; flex-shrink: 0;
    height: 28px; padding: 0 11px; box-sizing: border-box;
    background: transparent; color: var(--cm-text-secondary);
    border: 1px solid var(--cm-border-subtle); border-radius: 14px;
    font-size: 12.5px; font-weight: 500; font-family: var(--cm-font);
    white-space: nowrap; cursor: pointer;
    transition: background var(--cm-transition), border-color var(--cm-transition), color var(--cm-transition);
  }
  .chip:hover { color: var(--cm-text); border-color: var(--cm-border-strong); }
  .chip:focus-visible { outline: none; box-shadow: var(--cm-ring); }
  .chip.active {
    background: var(--cm-surface-raised); color: var(--cm-text);
    border-color: var(--cm-border-strong);
  }
  .chip .icon { display: inline-flex; align-items: center; color: var(--cm-text-secondary); }
  .chip.active .icon { color: var(--cm-acc-ink); }
  .chip .count {
    font-size: 10.5px; font-weight: 500; color: var(--cm-text-tertiary);
    font-family: var(--cm-mono);
  }
  .chip.active .count { color: var(--cm-text-secondary); }
`;
