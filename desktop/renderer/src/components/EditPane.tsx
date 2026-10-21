import { useEffect, useRef, useState } from 'react';
import type { ClipDto } from '../../../electron/ipc-types';
import { Badge } from './Badge';
import { Btn } from './Btn';
import { SourceIcon } from './SourceIcon';
import { relTime, sourceName } from '../lib/clipMeta';

const EDITABLE = ['text', 'link', 'code', 'color', 'emoji'];

export function EditPane({
  clip,
  onSave,
  onCancel,
}: {
  clip: ClipDto;
  onSave: (newId: number, pasteAfter: boolean) => void;
  onCancel: () => void;
}) {
  // Seed with `preview` for an instant first paint (avoids empty flash), then
  // swap to the full DB content once we've fetched it. Saving is disabled
  // until the full body is loaded so we never silently persist a truncated
  // edit back to disk.
  const [value, setValue] = useState(clip.preview);
  const [loaded, setLoaded] = useState(false);
  const ref = useRef<HTMLTextAreaElement>(null);
  const editable = EDITABLE.includes(clip.contentType);

  useEffect(() => {
    let cancelled = false;
    (async () => {
      try {
        const bytes = await window.clippy.getClipContent(clip.id);
        if (cancelled) return;
        // Text-shaped clips are always UTF-8 in the DB.
        setValue(new TextDecoder('utf-8').decode(bytes));
      } catch {
        // Fall back to preview; save stays gated on `loaded`.
      } finally {
        if (!cancelled) setLoaded(true);
      }
    })();
    return () => { cancelled = true; };
  }, [clip.id]);

  useEffect(() => {
    const el = ref.current;
    if (!el || !loaded) return;
    el.focus();
    el.setSelectionRange(el.value.length, el.value.length);
  }, [loaded]);

  useEffect(() => {
    function onKey(e: KeyboardEvent) {
      if (e.key === 'Escape') { e.preventDefault(); onCancel(); }
      else if (e.key === 'Enter' && e.ctrlKey) { e.preventDefault(); void save(true); }
      else if ((e.key === 's' || e.key === 'S') && e.ctrlKey) { e.preventDefault(); void save(false); }
    }
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  });

  async function save(paste: boolean) {
    if (!editable || !loaded) return;
    const newId = await window.clippy.saveEditedClip(clip.id, value);
    onSave(newId, paste);
  }

  if (!editable) return <div className="edit-na">Edit isn’t available for {clip.contentType} clips.</div>;

  const lines = value.split('\n').length;
  const long = lines > 1 || value.length > 120;
  const when = relTime(clip.createdAt);
  const app = sourceName(clip.sourceApp);
  return (
    <div className="edit">
      <div className="main">
        <div className="meta">
          <Badge type={clip.contentType} />
          <SourceIcon sourceApp={clip.sourceApp} />
          <span>{app ? `${app} · ` : ''}copied {when === 'now' ? 'just now' : `${when} ago`}</span>
        </div>
        <textarea
          ref={ref}
          className={`box ${long ? 'long' : 'short'} ${clip.contentType === 'code' || clip.contentType === 'link' ? 'mono' : ''}`}
          value={value}
          onChange={(e) => setValue(e.target.value)}
          spellCheck={clip.contentType === 'text'}
          rows={long ? undefined : 1}
        />
        <div className="counts">
          <span>{value.length.toLocaleString()} chars</span>
          <span>{lines} line{lines === 1 ? '' : 's'}</span>
          <span>Saving adds an edited copy — the original stays in history</span>
        </div>
      </div>
      <div className="side">
        <Btn kind="primary" full kbd="Ctrl ↵" disabled={!loaded} onClick={() => void save(true)}>{loaded ? 'Save & Paste' : 'Loading…'}</Btn>
        <div className="pair">
          <Btn full kbd="Ctrl S" disabled={!loaded} onClick={() => void save(false)}>Save</Btn>
          <Btn kind="ghost" full kbd="Esc" onClick={onCancel}>Cancel</Btn>
        </div>
      </div>
      <style>{css}</style>
    </div>
  );
}

const css = `
  .edit { height: 100%; display: grid; grid-template-columns: minmax(0, 1fr) 300px; gap: 20px; padding: 16px 20px; box-sizing: border-box; }
  .edit .main { display: flex; flex-direction: column; gap: 10px; min-width: 0; min-height: 0; }
  .edit .meta { display: flex; align-items: center; gap: 8px; font-size: 12px; font-weight: 500; color: var(--cm-text-secondary); }
  .edit .meta .src-icon { display: inline-flex; }
  .edit .box { resize: none; box-sizing: border-box; padding: 12px 14px; border-radius: 10px; outline: none;
    background: var(--cm-surface-sunken); border: 1px solid var(--cm-acc-ink); box-shadow: 0 0 0 3px color-mix(in srgb, var(--cm-accent) 15%, transparent);
    font: 400 14px/1.55 var(--cm-font); color: var(--cm-text); }
  :root[data-theme='light'] .edit .box { background: #fff; }
  .edit .box.mono { font-family: var(--cm-mono); }
  .edit .box.short { height: 48px; overflow: hidden; white-space: nowrap; }
  .edit .box.long { flex: 1; min-height: 0; }
  .edit .counts { display: flex; gap: 14px; font: 500 11px var(--cm-mono); color: var(--cm-text-secondary); }
  .edit .side { display: flex; flex-direction: column; gap: 8px; justify-content: flex-end; }
  .edit .pair { display: flex; gap: 8px; }
  .edit .pair .cm-btn { flex: 1 1 0; width: auto; min-width: 0; }
  .edit-na { height: 100%; display: flex; align-items: center; justify-content: center; color: var(--cm-text-secondary); font-size: 13px; }
`;
