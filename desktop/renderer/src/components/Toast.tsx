import type { ReactNode } from 'react';
import { File, type LucideIcon } from 'lucide-react';

/** v0.4 toast/banner: icon tile, title, mono sub-line, optional progress bar and action. */
export function Toast({
  icon: Icon = File,
  title,
  sub,
  progress,
  action,
  tone,
  width = 440,
}: {
  icon?: LucideIcon;
  title: ReactNode;
  sub?: ReactNode;
  progress?: number | null;
  action?: ReactNode;
  tone?: 'ok' | 'warn';
  width?: number | string;
}) {
  return (
    <div className={`cm-toast ${tone ? `cm-toast-${tone}` : ''}`} style={{ width }} role="status">
      <span className="ic"><Icon size={16} strokeWidth={1.8} /></span>
      <div className="body">
        <div className="title">{title}</div>
        {sub && <div className="sub">{sub}</div>}
        {progress != null && (
          <div className="bar"><div style={{ width: `${Math.max(0, Math.min(1, progress)) * 100}%` }} /></div>
        )}
      </div>
      {action}
      <style>{css}</style>
    </div>
  );
}

const css = `
  .cm-toast {
    display: flex; align-items: center; gap: 12px; box-sizing: border-box;
    padding: 10px 12px; border-radius: 12px;
    background: var(--cm-surface-raised); border: 1px solid var(--cm-border-strong);
    box-shadow: var(--cm-overlay-shadow);
    animation: cm-toast-in 150ms cubic-bezier(.2,.9,.3,1);
    --tone: var(--cm-acc-ink);
  }
  :root[data-theme='light'] .cm-toast { background: #fff; }
  .cm-toast-ok { --tone: var(--cm-ok); }
  .cm-toast-warn { --tone: var(--cm-warn-text); }
  .cm-toast .ic {
    width: 32px; height: 32px; border-radius: 8px; flex-shrink: 0;
    display: flex; align-items: center; justify-content: center;
    color: var(--tone); background: color-mix(in srgb, var(--tone) 12%, transparent);
  }
  .cm-toast .body { flex: 1; min-width: 0; }
  .cm-toast .title { font-size: 13px; font-weight: 500; color: var(--cm-text); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .cm-toast .sub { font-family: var(--cm-mono); font-size: 11px; color: var(--cm-text-secondary); margin-top: 3px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .cm-toast .bar { height: 3px; border-radius: 2px; background: var(--cm-surface-sunken); margin-top: 7px; overflow: hidden; }
  .cm-toast .bar > div { height: 100%; background: var(--cm-accent); transition: width 200ms linear; }
  @keyframes cm-toast-in { from { opacity: 0; transform: translateY(6px); } to { opacity: 1; transform: none; } }
`;
