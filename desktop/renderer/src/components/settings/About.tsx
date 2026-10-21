import { useEffect, useState, type ReactNode } from 'react';
import { RefreshCw } from 'lucide-react';
import type { AppInfo, Settings, UpdateInfo } from '../../../../electron/ipc-types';
import { Switch } from '../Switch';
import { Btn } from '../Btn';
import { Mark, Spin } from '../Mark';
import { ago } from '../Conn';
import { fmtBytes } from '../../lib/clipMeta';
import { SetTitle, Tile } from './Tile';

type Save = (patch: Partial<Settings>) => Promise<void>;
const REPO = 'https://github.com/parth181195/clippy';

function Col({ title, rows }: { title: string; rows: Array<[string, ReactNode]> }) {
  return (
    <Tile label={title}>
      <div className="ab-rows">{rows.map(([k, v]) => <div key={k} className="ab-row"><span className="k">{k}</span><span className="v">{v}</span></div>)}</div>
    </Tile>
  );
}

export function About({ s, save }: { s: Settings; save: Save }) {
  const [info, setInfo] = useState<AppInfo | null>(null);
  const [upd, setUpd] = useState<UpdateInfo | null>(null);
  const [checking, setChecking] = useState(false);
  useEffect(() => {
    void window.clippy.appInfo().then(setInfo);
    void window.clippy.checkUpdate(false).then(setUpd);
  }, []);
  const link = (href: string, text: string) => <button type="button" className="ab-link" onClick={() => void window.clippy.openExternal(href)}>{text}</button>;
  const phone = info?.phones.find((p) => p.appVersion);

  let status: ReactNode = <span className="ab-st">Not checked yet</span>;
  if (checking) status = <span className="ab-st"><Spin size={11} />Checking…</span>;
  else if (upd && !upd.ok) status = <span className="ab-st warn">Couldn’t check · {upd.error}</span>;
  else if (upd?.newer) status = <span className="ab-st acc">{link(upd.url ?? `${REPO}/releases`, `Clippy ${upd.latest} is available →`)}</span>;
  else if (upd) status = <span className="ab-st ok"><span className="dot" />Up to date · checked {ago(upd.checkedAt)}</span>;

  return (
    <>
      <SetTitle title="About" />
      <div className="ab-grid">
        <Tile label="">
          <div className="ab-hero">
            <Mark size={44} />
            <div><div className="ab-name">Clippy {info?.version ?? ''}</div>{status}</div>
          </div>
          <div className="ab-act">
            <Btn sm icon={RefreshCw} disabled={checking} onClick={async () => { setChecking(true); setUpd(await window.clippy.checkUpdate(true)); setChecking(false); }}>Check now</Btn>
            <span className="ab-auto">Check daily<Switch checked={s.autoUpdateCheck} onCheckedChange={(v) => save({ autoUpdateCheck: v })} /></span>
          </div>
        </Tile>
        <Col title="Build" rows={[
          ['Commit', info?.commit ?? '—'],
          ['Runtime', info ? `Electron ${info.electron.split('.')[0]} · Node ${info.node.split('.')[0]}` : '—'],
          ...(info?.platform === 'linux' ? [['Shell ext', info.shellExtension ? `v${info.shellExtension}${info.gnome ? ` · GNOME ${info.gnome}` : ''}` : 'not bundled'] as [string, ReactNode]] : []),
          ['Platform', info?.platform ?? '—'],
        ]} />
        <Col title="Data" rows={[
          ['History', info ? `${info.historyCount.toLocaleString()} clips · ${fmtBytes(info.dbBytes)}` : '—'],
          ['Codes', info ? `${info.codesCount} · ${info.codesBackend === 'gnome_libsecret' ? 'keyring' : info.codesBackend}` : '—'],
          ['Location', info?.dataDir.replace(/^\/home\/[^/]+/, '~') ?? '—'],
          ['Phone app', phone ? `${phone.appVersion}${upd?.latest && upd.latest !== phone.appVersion ? ` → ${upd.latest} available` : ''}` : info?.phones.length ? 'version not reported' : 'not paired'],
        ]} />
        <Col title="Links" rows={[
          ['Source', link(REPO, 'github.com/parth181195/clippy')],
          ['Changelog', link(`${REPO}/releases`, 'Release notes')],
          ['Issues', link(`${REPO}/issues/new`, 'Report a bug')],
          ['License', 'GPL-3.0'],
        ]} />
      </div>
      <style>{`
        .ab-grid { display: grid; grid-template-columns: 1.2fr 1fr 1fr 1fr; gap: 10px; }
        .ab-hero { display: flex; align-items: center; gap: 14px; }
        .ab-name { font-size: 20px; font-weight: 700; letter-spacing: -.4px; }
        .ab-st { display: flex; align-items: center; gap: 6px; font-size: 12px; font-weight: 500; color: var(--cm-text-secondary); margin-top: 3px; }
        .ab-st.ok { color: var(--cm-ok); }
        .ab-st.warn { color: var(--cm-warn-text); }
        .ab-st .dot { width: 6px; height: 6px; border-radius: 3px; background: var(--cm-ok); }
        .ab-act { display: flex; gap: 8px; align-items: center; }
        .ab-auto { display: flex; align-items: center; gap: 8px; font-size: 12px; font-weight: 500; color: var(--cm-text-secondary); }
        .ab-rows { display: flex; flex-direction: column; gap: 6px; }
        .ab-row { display: flex; gap: 10px; font: 400 12px var(--cm-mono); }
        .ab-row .k { width: 90px; flex-shrink: 0; color: var(--cm-text-secondary); }
        .ab-row .v { color: var(--cm-text); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; min-width: 0; }
        .ab-link { background: none; border: none; padding: 0; cursor: pointer; font: inherit; color: var(--cm-acc-ink); text-align: left; }
        .ab-link:hover { text-decoration: underline; }
      `}</style>
    </>
  );
}
