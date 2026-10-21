import { useEffect, useRef, useState } from 'react';
import { GripVertical, Pencil, Pin, Trash2 } from 'lucide-react';
import type { CodeDto } from '../../../../electron/ipc-types';
import { Monogram } from '../Badge';
import { issuerColor } from '../../lib/issuers';

const kindLabel = (c: CodeDto) => (c.kind === 'hotp' ? 'HOTP' : c.kind === 'steam' ? 'Steam' : `TOTP · ${c.period}s`);

/**
 * Manage list: rename (F2 / pencil), pin (P), reorder (Alt ↑↓ or drag), delete
 * (Del, then Del/↵ again to confirm).
 */
export function ManageCodes({ codes, onChanged }: { codes: CodeDto[]; onChanged: () => void }) {
  const [sel, setSel] = useState(0);
  const [editing, setEditing] = useState<number | null>(null);
  const [draft, setDraft] = useState('');
  const [confirmDel, setConfirmDel] = useState<number | null>(null);
  const [dragFrom, setDragFrom] = useState<number | null>(null);
  const inputRef = useRef<HTMLInputElement>(null);
  const cur = codes[Math.min(sel, codes.length - 1)];

  useEffect(() => { if (editing != null) inputRef.current?.select(); }, [editing]);

  async function move(from: number, to: number) {
    if (to < 0 || to >= codes.length || from === to) return;
    const ids = codes.map((c) => c.id);
    const [id] = ids.splice(from, 1);
    ids.splice(to, 0, id);
    await window.clippy.codesReorder(ids);
    setSel(to);
    onChanged();
  }
  async function rename(c: CodeDto) {
    setEditing(null);
    if (draft.trim() && draft.trim() !== c.issuer) { await window.clippy.codesUpdate(c.id, { issuer: draft }); onChanged(); }
  }
  async function del(c: CodeDto) {
    setConfirmDel(null);
    await window.clippy.codesDelete(c.id);
    setSel((i) => Math.max(0, Math.min(i, codes.length - 2)));
    onChanged();
  }

  useEffect(() => {
    const onKey = async (e: KeyboardEvent) => {
      if (editing != null || !cur) return;
      const i = codes.indexOf(cur);
      if (e.altKey && (e.key === 'ArrowUp' || e.key === 'ArrowDown')) { e.preventDefault(); await move(i, i + (e.key === 'ArrowUp' ? -1 : 1)); }
      else if (e.key === 'ArrowDown' || e.key === 'ArrowRight') { e.preventDefault(); setSel(Math.min(codes.length - 1, i + 1)); setConfirmDel(null); }
      else if (e.key === 'ArrowUp' || e.key === 'ArrowLeft') { e.preventDefault(); setSel(Math.max(0, i - 1)); setConfirmDel(null); }
      else if (e.key === 'F2') { e.preventDefault(); setDraft(cur.issuer); setEditing(cur.id); }
      else if ((e.key === 'p' || e.key === 'P') && !e.ctrlKey) { e.preventDefault(); await window.clippy.codesUpdate(cur.id, { pinned: !cur.pinned }); onChanged(); }
      else if (e.key === 'Delete' || (confirmDel === cur.id && e.key === 'Enter')) {
        e.preventDefault();
        if (confirmDel === cur.id) await del(cur); else setConfirmDel(cur.id);
      }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  });

  return (
    <div className="manage">
      {codes.map((c, i) => (
        <div
          key={c.id}
          className={`mrow ${c === cur ? 'sel' : ''} ${dragFrom === i ? 'drag' : ''}`}
          onClick={() => { setSel(i); setConfirmDel(null); }}
          draggable={editing == null}
          onDragStart={() => setDragFrom(i)}
          onDragOver={(e) => e.preventDefault()}
          onDrop={() => { if (dragFrom != null) void move(dragFrom, i); setDragFrom(null); }}
          onDragEnd={() => setDragFrom(null)}
        >
          <GripVertical size={14} strokeWidth={1.6} className="grip" />
          <Monogram name={c.issuer} color={issuerColor(c.issuer)} size={22} />
          {editing === c.id ? (
            <input
              ref={inputRef}
              className="name-input"
              value={draft}
              onChange={(e) => setDraft(e.target.value)}
              onBlur={() => void rename(c)}
              onKeyDown={(e) => {
                if (e.key === 'Enter') { e.preventDefault(); void rename(c); }
                if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); setEditing(null); }
              }}
            />
          ) : (
            <span className="name">{c.issuer}</span>
          )}
          <span className="acct">{c.account}</span>
          <span className="tags">{c.tags.map((t) => <span key={t} className="tag">{t}</span>)}</span>
          <span className="kind">{kindLabel(c)}</span>
          {confirmDel === c.id ? (
            <span className="confirm">Delete? <b>Del</b> / <b>↵</b></span>
          ) : (
            <span className="acts">
              <button type="button" className={c.pinned ? 'on' : ''} aria-label={c.pinned ? 'Unpin' : 'Pin'}
                onClick={async (e) => { e.stopPropagation(); await window.clippy.codesUpdate(c.id, { pinned: !c.pinned }); onChanged(); }}>
                <Pin size={14} strokeWidth={c.pinned ? 2.2 : 1.6} />
              </button>
              <button type="button" aria-label="Rename" onClick={(e) => { e.stopPropagation(); setSel(i); setDraft(c.issuer); setEditing(c.id); }}>
                <Pencil size={14} strokeWidth={1.6} />
              </button>
              <button type="button" aria-label="Delete" onClick={(e) => { e.stopPropagation(); setSel(i); setConfirmDel(c.id); }}>
                <Trash2 size={14} strokeWidth={1.6} />
              </button>
            </span>
          )}
        </div>
      ))}
      <style>{css}</style>
    </div>
  );
}

const css = `
  .manage { height: 100%; padding: 10px 18px; box-sizing: border-box; display: grid; grid-template-columns: 1fr 1fr; gap: 4px 20px; align-content: start; overflow-y: auto; }
  .mrow { display: flex; align-items: center; gap: 10px; height: 38px; padding: 0 10px 0 4px; border-radius: 9px; box-sizing: border-box; border: 1px solid transparent; cursor: default; }
  .mrow:hover { background: var(--cm-surface); }
  .mrow.sel { background: var(--cm-surface-raised); border-color: var(--cm-acc-ink); }
  .mrow.drag { opacity: .5; }
  .mrow .grip { color: var(--cm-text-tertiary); cursor: grab; flex-shrink: 0; }
  .mrow .name { width: 180px; flex-shrink: 0; font-size: 13px; font-weight: 500; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .mrow .name-input { width: 180px; flex-shrink: 0; height: 28px; box-sizing: border-box; padding: 0 9px; border-radius: 8px; outline: none;
    background: var(--cm-surface-sunken); border: 1px solid var(--cm-acc-ink); box-shadow: 0 0 0 3px color-mix(in srgb, var(--cm-accent) 16%, transparent);
    color: var(--cm-text); font: 400 13px var(--cm-font); }
  .mrow .acct { flex: 1; min-width: 0; font-size: 12px; color: var(--cm-text-secondary); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .mrow .tags { display: flex; gap: 4px; }
  .mrow .tag { height: 18px; padding: 0 6px; border-radius: 5px; border: 1px solid var(--cm-border-strong); font-size: 10.5px; color: var(--cm-text-secondary); display: inline-flex; align-items: center; }
  .mrow .kind { width: 70px; text-align: right; font: 500 10.5px var(--cm-mono); color: var(--cm-text-secondary); flex-shrink: 0; }
  .mrow .acts { display: flex; gap: 2px; }
  .mrow .acts button { width: 26px; height: 26px; border-radius: 6px; border: none; background: transparent; color: var(--cm-text-secondary);
    display: flex; align-items: center; justify-content: center; cursor: pointer; }
  .mrow .acts button:hover { background: var(--cm-surface-sunken); color: var(--cm-text); }
  .mrow .acts button.on { color: var(--cm-acc-ink); }
  .mrow .confirm { font-size: 12px; color: var(--cm-warn-text); white-space: nowrap; }
  .mrow .confirm b { font-family: var(--cm-mono); font-weight: 600; }
`;
