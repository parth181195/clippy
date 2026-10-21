import { Smartphone, Trash2 } from 'lucide-react';
import { Btn } from './Btn';

/** Floating action bar while clips are multi-selected (Ctrl / Shift click). */
export function MultiBar({
  count, canMerge, canSend, onPaste, onMerge, onSend, onDelete, onClear,
}: {
  count: number;
  canMerge: boolean;
  canSend: boolean;
  onPaste: () => void;
  onMerge: () => void;
  onSend: () => void;
  onDelete: () => void;
  onClear: () => void;
}) {
  return (
    <div className="multibar" role="toolbar" aria-label={`${count} clips selected`}>
      <span className="n">{count}</span>selected
      <span className="sep" />
      <Btn sm kind="primary" kbd="↵" onClick={onPaste}>Paste all</Btn>
      <Btn sm kbd="M" disabled={!canMerge} onClick={onMerge}>Merge</Btn>
      <Btn sm icon={Smartphone} kbd="Ctrl S" disabled={!canSend} onClick={onSend}>Send</Btn>
      <Btn sm kind="danger" icon={Trash2} kbd="Del" onClick={onDelete}>Delete</Btn>
      <Btn sm kind="ghost" kbd="Esc" onClick={onClear}>Clear</Btn>
      <style>{css}</style>
    </div>
  );
}

const css = `
  .multibar { position: absolute; left: 50%; bottom: 48px; transform: translateX(-50%); z-index: 40;
    display: flex; align-items: center; gap: 10px; padding: 6px 6px 6px 14px; border-radius: 12px; white-space: nowrap;
    background: var(--cm-surface-raised); border: 1px solid var(--cm-border-strong); box-shadow: var(--cm-overlay-shadow);
    font-size: 13px; font-weight: 500; color: var(--cm-text); animation: cm-toast-in 150ms cubic-bezier(.2,.9,.3,1); }
  :root[data-theme='light'] .multibar { background: #fff; }
  .multibar .n { width: 20px; height: 20px; border-radius: 10px; display: flex; align-items: center; justify-content: center;
    background: var(--cm-accent); color: var(--cm-on-acc); font: 700 11px var(--cm-mono); }
  .multibar .sep { width: 1px; height: 18px; background: var(--cm-border-strong); }
`;
