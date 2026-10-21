import type { ReactNode } from 'react';
import type { LucideIcon } from 'lucide-react';

/** v0.4 empty state: icon tile, title, hint and optional action buttons. */
export function EmptyState({
  icon: Icon,
  title,
  hint,
  tone,
  children,
}: {
  icon?: LucideIcon;
  title: ReactNode;
  hint?: ReactNode;
  tone?: 'warn';
  children?: ReactNode;
}) {
  return (
    <div className={`cm-empty ${tone === 'warn' ? 'warn' : ''}`}>
      {Icon && <span className="ic"><Icon size={20} strokeWidth={1.6} /></span>}
      <div className="title">{title}</div>
      {hint && <div className="hint">{hint}</div>}
      {children && <div className="actions">{children}</div>}
      <style>{css}</style>
    </div>
  );
}

const css = `
  .cm-empty {
    height: 100%; display: flex; flex-direction: column;
    align-items: center; justify-content: center; gap: 10px;
    text-align: center; padding: 0 20px; box-sizing: border-box;
  }
  .cm-empty .ic {
    width: 44px; height: 44px; border-radius: 12px;
    display: flex; align-items: center; justify-content: center;
    background: var(--cm-surface); border: 1px solid var(--cm-border-subtle);
    color: var(--cm-text-secondary);
  }
  .cm-empty.warn .ic {
    color: var(--cm-warn-text);
    background: color-mix(in srgb, var(--cm-warn) 12%, transparent);
    border-color: color-mix(in srgb, var(--cm-warn) 33%, transparent);
  }
  .cm-empty .title { font-size: 15px; font-weight: 600; color: var(--cm-text); margin-top: 2px; }
  .cm-empty .hint { font-size: 13px; line-height: 1.5; color: var(--cm-text-secondary); max-width: 460px; text-wrap: pretty; }
  .cm-empty .actions { display: flex; gap: 8px; margin-top: 6px; align-items: center; }
`;
