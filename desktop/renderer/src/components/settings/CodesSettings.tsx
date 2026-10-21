import { useEffect, useState } from 'react';
import { AlertTriangle, Plus, ShieldCheck, Upload } from 'lucide-react';
import type { CodesStorage, Settings } from '../../../../electron/ipc-types';
import { Switch } from '../Switch';
import { Btn } from '../Btn';
import { Badge, Monogram } from '../Badge';
import { SetTitle, Tile } from './Tile';
import { useCodesStore } from '../../lib/store';

type Save = (patch: Partial<Settings>) => Promise<void>;

const BACKENDS: Record<string, string> = {
  gnome_libsecret: 'your GNOME keyring', kwallet: 'KWallet', kwallet5: 'KWallet', kwallet6: 'KWallet', darwin: 'the macOS Keychain', win32: 'Windows DPAPI',
};

export function CodesSettings({ s, save, onImport, onAdd, onManage }: { s: Settings; save: Save; onImport: () => void; onAdd: () => void; onManage: () => void }) {
  const codes = useCodesStore((st) => st.codes);
  const [storage, setStorage] = useState<CodesStorage | null>(null);
  useEffect(() => { void window.clippy.codesStorage().then(setStorage); }, []);
  const pinned = codes.filter((c) => c.pinned).length;

  return (
    <>
      <SetTitle
        title="Two-factor codes"
        desc="Codes live only on this computer — never in clip history, never synced to your phone."
        right={storage && (storage.ok ? (
          <span className="cs-store ok"><ShieldCheck size={14} strokeWidth={1.8} />Secrets encrypted with {BACKENDS[storage.backend] ?? storage.backend}</span>
        ) : (
          <span className="cs-store warn"><AlertTriangle size={14} strokeWidth={1.8} />No system keyring — codes can’t be stored</span>
        ))}
      />
      <div className="cs-grid">
        <Tile label="Import from Ente Auth" hint="In Ente Auth: Settings → Data → Export codes" style={{ gridRow: 'span 2' }}
          control={<Monogram name="Ente" color="#8E5CF7" size={30} />}>
          <div className="cs-btns">
            <Btn kind="primary" icon={Upload} onClick={onImport} disabled={storage?.ok === false}>Import file…</Btn>
            <Btn icon={Plus} onClick={onAdd} disabled={storage?.ok === false}>Add manually</Btn>
          </div>
          <div className="cs-meta">
            <Badge type="2fa" label={`${codes.length} code${codes.length === 1 ? '' : 's'}`} />
            {pinned > 0 && <span>{pinned} pinned</span>}
            <span className="grow" />
            {codes.length > 0 && <button type="button" className="cs-link" onClick={onManage}>Manage list →</button>}
          </div>
        </Tile>
        <Tile label="Clear clipboard after paste" hint="Wipes the code 30 s after pasting or copying it"
          control={<Switch checked={s.codesClearClipboard} onCheckedChange={(v) => save({ codesClearClipboard: v })} />} />
        <Tile label="Mask codes" hint="Blurred until a card is focused · always on while screen sharing"
          control={<Switch checked={s.codesMask} onCheckedChange={(v) => save({ codesMask: v })} />} />
        <Tile label="Show next code" hint="In the last 5 s of each period"
          control={<Switch checked={s.codesShowNext} onCheckedChange={(v) => save({ codesShowNext: v })} />} />
        <Tile label="Open codes" hint="Bind a hotkey in Hotkeys → Open 2FA codes"
          control={<span className="cs-kb">{s.hotkeyCodes || 'not set'}</span>} />
      </div>
      <style>{`
        .cs-grid { display: grid; grid-template-columns: 440px repeat(2, minmax(0, 1fr)); grid-template-rows: auto auto; gap: 10px; }
        .cs-btns { display: flex; gap: 8px; margin-top: auto; }
        .cs-meta { display: flex; align-items: center; gap: 8px; font-size: 12px; font-weight: 500; color: var(--cm-text-secondary); }
        .cs-meta .grow { flex: 1; }
        .cs-link { background: none; border: none; padding: 0; cursor: pointer; font: 500 12px var(--cm-font); color: var(--cm-acc-ink); }
        .cs-store { display: inline-flex; align-items: center; gap: 6px; font-size: 12px; font-weight: 500; white-space: nowrap; }
        .cs-store.ok { color: var(--cm-ok); }
        .cs-store.warn { color: var(--cm-warn-text); }
        .cs-kb { font: 500 12px var(--cm-mono); color: var(--cm-text-secondary); }
      `}</style>
    </>
  );
}
