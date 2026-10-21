import { useEffect, useState } from 'react';
import { ExternalLink, Plus, Terminal, X } from 'lucide-react';
import type { ClipActionDto } from '../../../../electron/ipc-types';
import { Btn } from '../Btn';
import { Kbd } from '../Kbd';
import { SetTitle, Tile } from './Tile';
import { TextInput } from './controls';

const TYPES: Array<[string, string]> = [['text', 'Text'], ['link', 'Link'], ['code', 'Code'], ['color', 'Color'], ['image', 'Image'], ['file', 'File']];

export function Actions() {
  const [type, setType] = useState('link');
  const [lists, setLists] = useState<Record<string, ClipActionDto[]>>({});
  const [label, setLabel] = useState('');
  const [command, setCommand] = useState('');

  async function refresh() {
    const pairs = await Promise.all(TYPES.map(async ([t]) => [t, await window.clippy.actionsList(t)] as const));
    setLists(Object.fromEntries(pairs));
  }
  useEffect(() => { void refresh(); }, []);

  async function add() {
    const cmd = command.trim();
    if (!cmd) return;
    await window.clippy.actionAdd(type, label.trim() || cmd, cmd, []);
    setLabel('');
    setCommand('');
    await refresh();
  }
  const list = lists[type] ?? [];
  const typeName = TYPES.find(([t]) => t === type)?.[1] ?? type;

  return (
    <>
      <SetTitle title="Actions" desc="Per-type actions appear in a clip’s right-click menu." />
      <div className="acts-grid">
        <div className="types">
          {TYPES.map(([t, name]) => (
            <button key={t} type="button" className={t === type ? 'on' : ''} onClick={() => setType(t)}>
              {name}<span>{lists[t]?.length ?? 0}</span>
            </button>
          ))}
        </div>
        <div className="rows">
          {list.length === 0 && <div className="none">No actions for {typeName.toLowerCase()} clips yet.</div>}
          {list.map((a, i) => (
            <div key={a.id} className="row">
              {a.kind === 'open_url' ? <ExternalLink size={14} strokeWidth={1.6} /> : <Terminal size={14} strokeWidth={1.6} />}
              <span className="lbl">{a.label}</span>
              <span className="cmd">{a.kind === 'open_url' ? 'xdg-open <url>' : `${a.command}${a.args.length ? ' ' + a.args.join(' ') : ''} <clip>`}</span>
              {i < 9 && <Kbd>{i + 1}</Kbd>}
              {a.kind === 'open_url' || a.isDefault ? (
                <span className="tag">built-in</span>
              ) : (
                <button type="button" className="del" aria-label={`Remove ${a.label}`} onClick={async () => { await window.clippy.actionRemove(a.id); await refresh(); }}>
                  <X size={13} strokeWidth={1.8} />
                </button>
              )}
            </div>
          ))}
        </div>
        <Tile label={`New ${typeName.toLowerCase()} action`}>
          <form className="new" onSubmit={(e) => { e.preventDefault(); void add(); }}>
            <div className="line">
              <TextInput h={30} w={130} value={label} onChange={(e) => setLabel(e.target.value)} placeholder="Label" />
              <TextInput h={30} mono value={command} onChange={(e) => setCommand(e.target.value)} placeholder="command, e.g. code" />
            </div>
            <div className="hint">The clip is passed as the final argument — no shell, so it’s injection-safe.</div>
            <div className="line end"><Btn sm kind="primary" icon={Plus} kbd="↵" type="submit" disabled={!command.trim()}>Add</Btn></div>
          </form>
        </Tile>
      </div>
      <style>{`
        .acts-grid { display: grid; grid-template-columns: 150px minmax(0, 1fr) 380px; gap: 14px; min-height: 0; }
        .acts-grid .types { display: flex; flex-direction: column; gap: 2px; }
        .acts-grid .types button { display: flex; align-items: center; justify-content: space-between; height: 28px; padding: 0 10px; border-radius: 7px; border: none;
          background: transparent; cursor: pointer; font: 500 12.5px var(--cm-font); color: var(--cm-text-secondary); }
        .acts-grid .types button.on { background: var(--cm-surface-raised); color: var(--cm-text); }
        .acts-grid .types button span { font: 500 10.5px var(--cm-mono); color: var(--cm-text-tertiary); }
        .acts-grid .rows { display: flex; flex-direction: column; gap: 6px; overflow-y: auto; max-height: 220px; }
        .acts-grid .none { font-size: 12.5px; color: var(--cm-text-secondary); padding: 10px 2px; }
        .acts-grid .row { display: flex; align-items: center; gap: 10px; height: 40px; flex-shrink: 0; padding: 0 12px; border-radius: 10px;
          background: var(--cm-surface); border: 1px solid var(--cm-border-subtle); color: var(--cm-text-secondary); }
        :root[data-theme='light'] .acts-grid .row { background: #fff; }
        .acts-grid .row .lbl { width: 170px; font-size: 13px; font-weight: 500; color: var(--cm-text); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
        .acts-grid .row .cmd { flex: 1; min-width: 0; font: 400 12px var(--cm-mono); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
        .acts-grid .row .tag { width: 56px; text-align: right; font: 500 10.5px var(--cm-mono); color: var(--cm-text-tertiary); }
        .acts-grid .row .del { width: 24px; height: 24px; border-radius: 6px; border: none; background: transparent; color: var(--cm-text-secondary); display: flex; align-items: center; justify-content: center; cursor: pointer; }
        .acts-grid .row .del:hover { background: var(--cm-surface-raised); color: var(--cm-warn-text); }
        .acts-grid .new { display: flex; flex-direction: column; gap: 8px; }
        .acts-grid .new .line { display: flex; gap: 8px; }
        .acts-grid .new .line.end { justify-content: flex-end; }
        .acts-grid .new .hint { font-size: 11.5px; line-height: 1.4; color: var(--cm-text-secondary); }
      `}</style>
    </>
  );
}
