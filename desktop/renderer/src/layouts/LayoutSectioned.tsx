import { useEffect, useRef } from 'react';
import { Pencil, Pin, Smartphone, Star, Trash2 } from 'lucide-react';
import type { ClipDto } from '../../../electron/ipc-types';
import { Badge, Monogram } from '../components/Badge';
import { SourceIcon } from '../components/SourceIcon';
import { useBlobUrl } from '../components/ClipPreview';
import { fmtBytes, guessLanguage, hashColor, hostOf, relTime } from '../lib/clipMeta';
import type { LayoutProps } from './types';

type Group = { label: string; items: ClipDto[] };

function buildGroups(cs: ClipDto[], searchActive: boolean): Group[] {
  if (searchActive) return [{ label: 'Results', items: cs }];
  // Pinned clips stay in their date group (the list is already pinned-first).
  const midnight = new Date().setHours(0, 0, 0, 0);
  const today = cs.filter((c) => c.createdAt >= midnight);
  const earlier = cs.filter((c) => c.createdAt < midnight);
  const g: Group[] = [];
  if (today.length) g.push({ label: 'Today', items: today });
  if (earlier.length) g.push({ label: 'Earlier', items: earlier });
  return g;
}

function rowText(c: ClipDto): string {
  if (c.contentType === 'link') return c.linkTitle ?? c.preview.trim();
  if (c.contentType === 'image') return `Image · ${fmtBytes(c.byteSize)}`;
  if (c.contentType === 'color') return c.preview.trim().toUpperCase();
  return c.preview.split('\n')[0];
}

function RowThumb({ c }: { c: ClipDto }) {
  const img = useBlobUrl(async () => (c.contentType === 'image' ? window.clippy.getThumbnail(c.id) : null), [c.id, c.contentType]);
  if (c.contentType === 'color') return <span className="thumb sw" style={{ background: c.preview.trim() }} />;
  if (c.contentType === 'image') return img ? <img className="thumb img" src={img} alt="" /> : <span className="thumb img" />;
  if (c.contentType === 'link') { const h = hostOf(c.preview); return <Monogram name={h} color={hashColor(h)} size={16} />; }
  return null;
}

export function LayoutSectioned({ clips, selectedHash, onSelect, buildActions, canSend, searchActive = false }: LayoutProps) {
  const ref = useRef<HTMLDivElement>(null);
  const groups = buildGroups(clips, searchActive);
  useEffect(() => {
    ref.current?.querySelector('.srow.selected')?.scrollIntoView({ block: 'nearest' });
  }, [selectedHash]);

  return (
    <div className="sect" ref={ref} style={{ gridTemplateColumns: `repeat(${Math.max(1, groups.length)}, minmax(0, 1fr))` }}>
      {groups.map((g) => (
        <div key={g.label} className="sect-col">
          <div className="sect-head">{g.label}<span className="n">{g.items.length}</span><span className="rule" /></div>
          <div className="sect-rows">
            {g.items.map((c) => {
              const acts = buildActions?.(c);
              return (
                <div
                  key={c.id}
                  role="button"
                  tabIndex={-1}
                  className={`srow ${c.hash === selectedHash ? 'selected' : ''}`}
                  onClick={(e) => onSelect(c.hash, { ctrlKey: e.ctrlKey, metaKey: e.metaKey, shiftKey: e.shiftKey })}
                >
                  <span className="bcol"><Badge type={c.contentType} label={c.contentType === 'code' ? guessLanguage(c.preview) : undefined} /></span>
                  <RowThumb c={c} />
                  <span className={`txt ${c.contentType === 'code' ? 'mono' : ''}`}>{rowText(c)}</span>
                  {c.isPinned && <Pin size={12} strokeWidth={2} className="pin" />}
                  <span className="idle">
                    <SourceIcon sourceApp={c.sourceApp} size={13} />
                    {c.isFavorite ? <Star size={12} strokeWidth={1.8} fill="currentColor" className="fav" /> : <span className="fav-sp" />}
                    <span className="t">{relTime(c.createdAt)}</span>
                  </span>
                  {acts && (
                    <span className="acts" onClick={(e) => e.stopPropagation()}>
                      <button type="button" disabled={!canSend?.(c)} onClick={acts.onSend} aria-label="Send to phone"><Smartphone size={13} strokeWidth={1.6} /></button>
                      <button type="button" onClick={acts.onToggleFavorite} aria-label="Favorite"><Star size={13} strokeWidth={1.6} fill={c.isFavorite ? 'currentColor' : 'none'} /></button>
                      <button type="button" onClick={acts.onEdit} aria-label="Edit"><Pencil size={13} strokeWidth={1.6} /></button>
                      <button type="button" onClick={acts.onDelete} aria-label="Delete"><Trash2 size={13} strokeWidth={1.6} /></button>
                    </span>
                  )}
                </div>
              );
            })}
          </div>
        </div>
      ))}
      <style>{css}</style>
    </div>
  );
}

const css = `
  .sect { height: 100%; display: grid; gap: 28px; padding: 10px 18px; box-sizing: border-box; overflow: hidden; }
  .sect-col { min-width: 0; min-height: 0; display: flex; flex-direction: column; }
  .sect-head { display: flex; align-items: center; gap: 8px; padding: 4px 10px 6px; font: 600 10.5px var(--cm-mono); letter-spacing: 1px; color: var(--cm-text-secondary); text-transform: uppercase; }
  .sect-head .n { color: var(--cm-text-tertiary); }
  .sect-head .rule { flex: 1; height: 1px; background: var(--cm-border-subtle); }
  .sect-rows { flex: 1; min-height: 0; overflow-y: auto; display: flex; flex-direction: column; gap: 2px; }
  .srow { height: 36px; flex-shrink: 0; display: flex; align-items: center; gap: 10px; padding: 0 10px; border-radius: 8px; box-sizing: border-box;
    border: 1px solid transparent; cursor: pointer; outline: none; }
  .srow:hover { background: var(--cm-surface-raised); }
  .srow.selected { background: var(--cm-surface-raised); border-color: var(--cm-acc-ink); box-shadow: 0 0 0 3px color-mix(in srgb, var(--cm-accent) 15%, transparent); }
  .srow .bcol { width: 52px; flex-shrink: 0; display: flex; }
  .srow .thumb { flex-shrink: 0; }
  .srow .thumb.sw { width: 16px; height: 16px; border-radius: 4px; }
  .srow .thumb.img { width: 22px; height: 16px; border-radius: 3px; object-fit: cover; border: 1px solid var(--cm-border-subtle); background: var(--cm-surface-sunken); box-sizing: border-box; }
  .srow .txt { flex: 1; min-width: 0; font-size: 13px; color: var(--cm-text); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .srow .txt.mono { font-family: var(--cm-mono); font-size: 12px; }
  .srow .pin { color: var(--cm-acc-ink); flex-shrink: 0; }
  .srow .idle { display: flex; align-items: center; gap: 10px; flex-shrink: 0; }
  .srow .src-icon { display: inline-flex; }
  .srow .fav { color: var(--cm-acc-ink); }
  .srow .fav-sp { width: 12px; }
  .srow .t { width: 30px; text-align: right; font: 500 11px var(--cm-mono); color: var(--cm-text-secondary); }
  .srow .acts { display: none; gap: 2px; flex-shrink: 0; }
  .srow:hover .acts { display: flex; }
  .srow:hover .idle { display: none; }
  .srow .acts button { width: 24px; height: 24px; border-radius: 6px; border: none; background: transparent; color: var(--cm-text-secondary);
    display: flex; align-items: center; justify-content: center; cursor: pointer; }
  .srow .acts button:hover:not(:disabled) { background: var(--cm-surface); color: var(--cm-text); }
  .srow .acts button:disabled { opacity: .35; cursor: default; }
`;
