import { useEffect, useRef, useState } from 'react';
import { Pencil, QrCode, Smartphone } from 'lucide-react';
import type { SyncDeviceDto } from '../../../../electron/ipc-types';
import { Btn } from '../Btn';
import { Keys } from '../Kbd';
import { Conn, ago } from '../Conn';
import { SetTitle } from './Tile';
import { TextInput } from './controls';

function DeviceCard({ d, onChanged }: { d: SyncDeviceDto; onChanged: () => void }) {
  const [renaming, setRenaming] = useState(false);
  const [name, setName] = useState(d.name);
  const [confirm, setConfirm] = useState(false);
  const ref = useRef<HTMLInputElement>(null);
  useEffect(() => { if (renaming) ref.current?.select(); }, [renaming]);
  const meta = [d.os, d.appVersion && `Clippy ${d.appVersion}`].filter(Boolean).join(' · ') || 'Android';

  async function saveName() {
    setRenaming(false);
    if (name.trim() && name.trim() !== d.name) { await window.clippy.renameDevice(d.deviceId, name.trim()); onChanged(); }
  }
  return (
    <div className={`dev ${renaming ? 'renaming' : ''}`}>
      <div className="top">
        <span className={`ic ${d.isConnected ? 'on' : ''}`}><Smartphone size={19} strokeWidth={1.6} /></span>
        <div className="who">
          {renaming ? (
            <form onSubmit={(e) => { e.preventDefault(); void saveName(); }}>
              <TextInput ref={ref} h={30} value={name} onChange={(e) => setName(e.target.value)} onBlur={() => void saveName()}
                onKeyDown={(e) => { if (e.key === 'Escape') { e.stopPropagation(); setName(d.name); setRenaming(false); } }} />
            </form>
          ) : <div className="name">{d.name}</div>}
          <div className="meta">{meta}</div>
        </div>
      </div>
      <div className="bot">
        <Conn state={d.isConnected ? 'synced' : 'offline'} device={d.name} ago={d.isConnected ? null : ago(d.lastSeen)} />
        <span className="grow" />
        {confirm ? (
          <>
            <Btn sm kind="ghost" onClick={() => setConfirm(false)}>Cancel</Btn>
            <Btn sm kind="danger" onClick={async () => { await window.clippy.unpairDevice(d.deviceId); onChanged(); }}>Unpair</Btn>
          </>
        ) : renaming ? (
          <Btn sm kind="primary" kbd="↵" onClick={() => void saveName()}>Save</Btn>
        ) : (
          <>
            <Btn sm kind="ghost" icon={Pencil} onClick={() => setRenaming(true)}>Rename</Btn>
            <Btn sm kind="danger" onClick={() => setConfirm(true)}>Unpair</Btn>
          </>
        )}
      </div>
    </div>
  );
}

export function Devices({ onPair }: { onPair: () => void }) {
  const [devices, setDevices] = useState<SyncDeviceDto[]>([]);
  const refresh = () => window.clippy.listSyncDevices().then((ds) => setDevices(ds.filter((d) => !d.isRevoked))).catch(() => {});
  useEffect(() => {
    void refresh();
    return window.clippy.onConnState(() => void refresh());
  }, []);

  return (
    <>
      <SetTitle title="Devices" desc="Paired over your LAN; every message is end-to-end encrypted. Nothing leaves the network." />
      <div className="devs">
        {devices.map((d) => <DeviceCard key={d.deviceId} d={d} onChanged={() => void refresh()} />)}
        <button type="button" className="add" onClick={onPair}>
          <QrCode size={22} strokeWidth={1.6} />
          <span>{devices.length ? 'Pair another device' : 'Pair your phone'}</span>
          <Keys k={['Ctrl', 'P']} />
        </button>
      </div>
      <style>{`
        .devs { display: flex; gap: 12px; overflow-x: auto; padding-bottom: 4px; }
        .dev { width: 380px; flex-shrink: 0; padding: 14px; box-sizing: border-box; border-radius: 14px; display: flex; flex-direction: column; gap: 12px;
          background: var(--cm-surface); border: 1px solid var(--cm-border-subtle); }
        :root[data-theme='light'] .dev { background: #fff; }
        .dev.renaming { border-color: var(--cm-acc-ink); }
        .dev .top { display: flex; align-items: center; gap: 12px; }
        .dev .ic { width: 40px; height: 40px; border-radius: 11px; flex-shrink: 0; display: flex; align-items: center; justify-content: center;
          background: var(--cm-surface-raised); color: var(--cm-text-secondary); }
        .dev .ic.on { color: var(--cm-ok); background: color-mix(in srgb, var(--cm-ok) 10%, transparent); }
        .dev .who { flex: 1; min-width: 0; }
        .dev .name { font-size: 14px; font-weight: 600; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
        .dev .meta { font: 400 11.5px var(--cm-mono); color: var(--cm-text-secondary); margin-top: 3px; }
        .dev .bot { display: flex; align-items: center; gap: 8px; }
        .dev .grow { flex: 1; }
        .devs .add { width: 300px; min-height: 108px; flex-shrink: 0; border-radius: 14px; border: 1.5px dashed var(--cm-border-strong); background: transparent; cursor: pointer;
          display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 8px; color: var(--cm-text-secondary); font-family: var(--cm-font); }
        .devs .add span { font-size: 13px; font-weight: 500; color: var(--cm-text); }
        .devs .add:hover { border-color: var(--cm-acc-ink); }
      `}</style>
    </>
  );
}
