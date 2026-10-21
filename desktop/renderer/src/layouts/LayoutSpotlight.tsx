import { ExternalLink, Pencil, Pin, Smartphone, Star } from 'lucide-react';
import { ClipCard } from '../components/ClipCard';
import { ClipPreview } from '../components/ClipPreview';
import { Badge } from '../components/Badge';
import { Btn } from '../components/Btn';
import { SourceIcon } from '../components/SourceIcon';
import { guessLanguage, relTime, sourceName } from '../lib/clipMeta';
import { wheelToHorizontal, type LayoutProps } from './types';

const EDITABLE = ['text', 'link', 'code', 'color', 'emoji'];

export function LayoutSpotlight({ clips, selectedHash, onSelect, buildActions, canSend, multiSelected, onPaste, onOpen }: LayoutProps) {
  const focus = clips.find((c) => c.hash === selectedHash) ?? clips[0];
  const rest = clips.filter((c) => c !== focus);
  const multiMode = (multiSelected?.size ?? 0) > 0;
  if (!focus) return null;
  const acts = buildActions?.(focus);
  const when = relTime(focus.createdAt);

  return (
    <div className="spot">
      <div className="spot-focus">
        <div className="meta">
          <Badge type={focus.contentType} label={focus.contentType === 'code' ? guessLanguage(focus.preview) : undefined} />
          <SourceIcon sourceApp={focus.sourceApp} />
          {focus.sourceApp && <span className="app">{sourceName(focus.sourceApp)}</span>}
          <span className="when">· copied {when === 'now' ? 'just now' : `${when} ago`}</span>
          <span className="grow" />
          {focus.isPinned && <span className="pinned"><Pin size={12} strokeWidth={2} />Pinned</span>}
          {focus.isFavorite && <Star size={14} strokeWidth={1.8} fill="currentColor" className="fav" />}
        </div>
        <div className="body"><ClipPreview clip={focus} big /></div>
        <div className="btns">
          <Btn kind="primary" sm kbd="↵" onClick={() => onPaste?.(focus)}>Paste</Btn>
          <Btn sm icon={Smartphone} kbd="Ctrl S" disabled={!canSend?.(focus)} onClick={acts?.onSend}>Send</Btn>
          {focus.contentType === 'link' && <Btn sm icon={ExternalLink} kbd="O" onClick={() => onOpen?.(focus)}>Open</Btn>}
          {EDITABLE.includes(focus.contentType) && <Btn sm kind="ghost" icon={Pencil} kbd="E" onClick={acts?.onEdit}>Edit</Btn>}
        </div>
      </div>
      <div className="spot-strip" onWheel={wheelToHorizontal}>
        {rest.map((c) => (
          <ClipCard
            key={c.id}
            clip={c}
            width={176}
            compact
            onSelect={(mod) => onSelect(c.hash, mod)}
            actions={buildActions?.(c)}
            canSend={canSend?.(c) ?? false}
            multiSelected={multiSelected?.has(c.hash) ?? false}
            multiMode={multiMode}
          />
        ))}
      </div>
      <style>{css}</style>
    </div>
  );
}

const css = `
  .spot { height: 100%; display: flex; }
  .spot-focus {
    width: 620px; flex-shrink: 0; box-sizing: border-box; padding: 16px 22px;
    display: flex; flex-direction: column; gap: 12px;
    border-right: 1px solid var(--cm-border-subtle); background: var(--cm-surface);
  }
  :root[data-theme='light'] .spot-focus { background: #fff; }
  .spot-focus .meta { display: flex; align-items: center; gap: 8px; min-width: 0; }
  .spot-focus .src-icon { display: inline-flex; flex-shrink: 0; }
  .spot-focus .app { font-size: 12px; font-weight: 500; color: var(--cm-text-secondary); white-space: nowrap; }
  .spot-focus .when { font: 400 11.5px var(--cm-mono); color: var(--cm-text-tertiary); white-space: nowrap; }
  .spot-focus .grow { flex: 1; }
  .spot-focus .pinned { display: inline-flex; align-items: center; gap: 4px; font-size: 10.5px; font-weight: 600; color: var(--cm-acc-ink); text-transform: uppercase; letter-spacing: .3px; }
  .spot-focus .fav { color: var(--cm-acc-ink); flex-shrink: 0; }
  .spot-focus .body { flex: 1; min-height: 0; overflow: hidden; }
  .spot-focus .btns { display: flex; gap: 8px; }
  .spot-strip { flex: 1; min-width: 0; display: flex; gap: 10px; padding: 14px 16px; box-sizing: border-box; overflow-x: auto; overflow-y: hidden; }
  .spot-strip::-webkit-scrollbar { height: 6px; }
  .spot-strip::-webkit-scrollbar-thumb { background: color-mix(in srgb, var(--cm-border-strong) 70%, transparent); border-radius: 3px; }
`;
