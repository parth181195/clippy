import { useState } from 'react';
import { AlertTriangle, Bell, Clock, EyeOff, Globe, Phone, Power, Smartphone, Trash2, Volume2 } from 'lucide-react';
import type { Settings } from '../../../../electron/ipc-types';
import { Switch } from '../Switch';
import { Btn } from '../Btn';
import { SetTitle, Tile, tileGrid } from './Tile';
import { Select } from './controls';

type Save = (patch: Partial<Settings>) => Promise<void>;

export function General({ s, save, onCleared }: { s: Settings; save: Save; onCleared: (n: number) => void }) {
  const [confirm, setConfirm] = useState(false);
  return (
    <>
      <SetTitle title="General" desc="Clippy stays quiet by default — no toasts, no per-clip notifications." />
      <div style={tileGrid()}>
        <Tile icon={Volume2} label="Sound on copy" hint="A soft tick when a clip is captured"
          control={<Switch checked={s.soundOnCopy} onCheckedChange={(v) => save({ soundOnCopy: v })} />} />
        <Tile icon={Bell} label="Notifications on copy" hint="Off keeps Clippy invisible until summoned"
          control={<Switch checked={s.notificationsOnCopy} onCheckedChange={(v) => save({ notificationsOnCopy: v })} />} />
        <Tile icon={Globe} label="Link previews" hint="Fetches page titles & favicons · makes network requests"
          control={<Switch checked={s.linkPreviewsEnabled} onCheckedChange={(v) => save({ linkPreviewsEnabled: v })} />} />
        <Tile icon={AlertTriangle} label="Crash reports" hint="Error reports to Sentry to help fix beta bugs"
          control={<Switch checked={s.errorReporting} onCheckedChange={(v) => save({ errorReporting: v })} />} />
        <Tile icon={Smartphone} label="Auto-sync to phone" hint="Text-shaped clips only · files are sent on demand"
          control={<Switch checked={s.autoSyncOutgoing} onCheckedChange={(v) => save({ autoSyncOutgoing: v })} />} />
        <Tile icon={Phone} label="Accept clips from phone" hint="Text your phone sends lands in history"
          control={<Switch checked={s.autoSyncIncoming} onCheckedChange={(v) => save({ autoSyncIncoming: v })} />} />
        <Tile icon={Clock} label="History size" hint="Oldest non-favorite clips roll off"
          control={<Select value={s.historySize} width={130} onChange={(v) => save({ historySize: v })}
            options={[50, 100, 250, 500, 1000, 2500, 5000, 10000].map((n) => [n, `${n.toLocaleString()} clips`] as [number, string])} />} />
        <Tile icon={EyeOff} label="Incognito resumes after" hint="Capture turns itself back on"
          control={<Select value={s.incognitoAutoDisableSecs} width={130} onChange={(v) => save({ incognitoAutoDisableSecs: v })}
            options={[[60, '1 minute'], [300, '5 minutes'], [900, '15 minutes'], [1800, '30 minutes'], [3600, '1 hour']]} />} />
        <Tile icon={Power} label="Launch at login" hint="Starts Clippy hidden with your session"
          control={<Switch checked={s.autostart} onCheckedChange={(v) => save({ autostart: v })} />} />
        <Tile icon={Trash2} label="Clear history" tone={confirm ? 'warn' : undefined}
          hint={confirm ? 'Deletes every clip that isn’t pinned or a favorite. This can’t be undone.' : 'Pinned and favorite clips — and 2FA codes — are kept'}
          control={confirm ? (
            <span style={{ display: 'flex', gap: 6 }}>
              <Btn sm kind="ghost" onClick={() => setConfirm(false)}>Cancel</Btn>
              <Btn sm kind="danger" onClick={async () => { setConfirm(false); onCleared((await window.clippy.clearHistory()).deleted); }}>Delete</Btn>
            </span>
          ) : <Btn sm kind="danger" onClick={() => setConfirm(true)}>Clear…</Btn>} />
      </div>
    </>
  );
}
