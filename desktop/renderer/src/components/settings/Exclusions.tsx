import { useEffect, useState } from 'react';
import { Plus, X } from 'lucide-react';
import type { Settings } from '../../../../electron/ipc-types';
import { Switch } from '../Switch';
import { Btn } from '../Btn';
import { Tile, SetTitle } from './Tile';
import { TextInput } from './controls';

type Save = (patch: Partial<Settings>) => Promise<void>;

export function Exclusions({ s, save }: { s: Settings; save: Save }) {
  const [apps, setApps] = useState<string[]>([]);
  const [detected, setDetected] = useState<Array<{ appId: string; name: string }>>([]);
  const [draft, setDraft] = useState('');

  async function refresh() {
    setApps(await window.clippy.exclusionsList());
    setDetected(await window.clippy.exclusionsDetect());
  }
  useEffect(() => { void refresh(); }, []);

  async function add(id: string) {
    const v = id.trim();
    if (!v) return;
    await window.clippy.exclusionsAdd(v);
    setDraft('');
    await refresh();
  }

  return (
    <>
      <SetTitle title="Exclusions" desc="Copies made while one of these apps is focused are never captured or synced." />
      <div className="excl">
        <Tile label="Add an app" hint="Desktop app id or window class, e.g. org.keepassxc.KeePassXC">
          <form style={{ display: 'flex', gap: 8 }} onSubmit={(e) => { e.preventDefault(); void add(draft); }}>
            <TextInput mono value={draft} onChange={(e) => setDraft(e.target.value)} placeholder="e.g. org.gnome.seahorse.Application" />
            <Btn sm kind="primary" icon={Plus} type="submit" disabled={!draft.trim()}>Add</Btn>
          </form>
          {detected.length > 0 && (
            <div className="det">
              <span className="lbl">Detected:</span>
              {detected.map((d) => (
                <button key={d.appId} type="button" className="det-chip" title={d.appId} onClick={() => void add(d.appId)}>
                  <Plus size={11} strokeWidth={2} />{d.name}
                </button>
              ))}
            </div>
          )}
        </Tile>
        <Tile
          label={`${apps.length} app${apps.length === 1 ? '' : 's'} excluded`}
          hint="Password managers and authenticators are added automatically"
          control={
            <span className="sens">Also skip copies marked sensitive
              <Switch checked={s.skipSensitive} onCheckedChange={(v) => save({ skipSensitive: v })} />
            </span>
          }
        >
          <div className="list">
            {apps.map((a) => (
              <span key={a} className="ex">{a}
                <button type="button" aria-label={`Remove ${a}`} onClick={async () => { await window.clippy.exclusionsRemove(a); await refresh(); }}>
                  <X size={12} strokeWidth={1.8} />
                </button>
              </span>
            ))}
          </div>
        </Tile>
      </div>
      <style>{`
        .excl { display: grid; grid-template-columns: 460px minmax(0, 1fr); gap: 14px; align-items: start; }
        .excl .det { display: flex; flex-wrap: wrap; gap: 6px; align-items: center; }
        .excl .det .lbl { font-size: 11px; font-weight: 500; color: var(--cm-text-secondary); }
        .excl .det-chip { display: inline-flex; align-items: center; gap: 5px; height: 24px; padding: 0 8px; border-radius: 12px; cursor: pointer;
          background: transparent; border: 1px dashed var(--cm-border-strong); font: 500 11.5px var(--cm-font); color: var(--cm-text-secondary); }
        .excl .det-chip:hover { color: var(--cm-text); border-color: var(--cm-acc-ink); }
        .excl .sens { display: flex; align-items: center; gap: 8px; font-size: 12px; font-weight: 500; color: var(--cm-text-secondary); white-space: nowrap; }
        .excl .list { display: flex; flex-wrap: wrap; gap: 8px; max-height: 150px; overflow-y: auto; }
        .excl .ex { display: inline-flex; align-items: center; gap: 8px; height: 30px; padding: 0 6px 0 11px; border-radius: 8px;
          background: var(--cm-surface-raised); border: 1px solid var(--cm-border-strong); font: 500 12px var(--cm-mono); color: var(--cm-text); }
        .excl .ex button { width: 20px; height: 20px; border-radius: 5px; border: none; background: transparent; color: var(--cm-text-secondary);
          display: flex; align-items: center; justify-content: center; cursor: pointer; }
        .excl .ex button:hover { background: var(--cm-surface-sunken); color: var(--cm-text); }
      `}</style>
    </>
  );
}
