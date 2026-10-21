import { useEffect, useState } from 'react';
import type { Settings } from '../../../../electron/ipc-types';
import { SetTitle, Tile, tileGrid } from './Tile';
import { HotkeyField } from './HotkeyField';

type Save = (patch: Partial<Settings>) => Promise<void>;
type HotkeyKey = 'hotkeyPanel' | 'hotkeyPasteLast' | 'hotkeyIncognito' | 'hotkeyPickColor' | 'hotkeyCodes';

const ROWS: Array<[HotkeyKey, string]> = [
  ['hotkeyPanel', 'Open panel'],
  ['hotkeyPasteLast', 'Quick-paste last clip'],
  ['hotkeyIncognito', 'Toggle incognito'],
  ['hotkeyPickColor', 'Pick color from screen'],
  ['hotkeyCodes', 'Open 2FA codes'],
];

export function Hotkeys({ s, save }: { s: Settings; save: Save }) {
  const [listening, setListening] = useState<HotkeyKey | null>(null);
  const [conflicts, setConflicts] = useState<Partial<Record<HotkeyKey, string | null>>>({});

  // Ask the shell which existing binding (if any) already owns each chord.
  useEffect(() => {
    let alive = true;
    void Promise.all(ROWS.map(async ([k]) => {
      const accel = s[k];
      return [k, accel ? await window.clippy.hotkeyConflict(accel, k) : null] as const;
    })).then((pairs) => { if (alive) setConflicts(Object.fromEntries(pairs)); });
    return () => { alive = false; };
  }, [s.hotkeyPanel, s.hotkeyPasteLast, s.hotkeyIncognito, s.hotkeyPickColor, s.hotkeyCodes]); // eslint-disable-line react-hooks/exhaustive-deps

  const dupes = (k: HotkeyKey) => ROWS.some(([o]) => o !== k && s[o] && s[o] === s[k]);
  return (
    <>
      <SetTitle title="Hotkeys" desc={window.clippy.platform === 'linux' ? 'Global shortcuts register as GNOME custom shortcuts — changes apply immediately.' : 'Global shortcuts apply immediately.'} />
      <div style={tileGrid(400)}>
        {ROWS.map(([k, label]) => {
          const clash = dupes(k) ? 'Also bound to another Clippy action' : conflicts[k] ? `Conflicts with ${conflicts[k]}` : null;
          return (
            <Tile key={k} label={label} focus={listening === k} tone={clash ? 'warn' : undefined}
              hint={listening === k ? 'Press the new shortcut… (Esc cancels)' : clash ?? undefined}
              control={<HotkeyField value={s[k] || null} onChange={(accel) => save({ [k]: accel })} onListening={(on) => setListening(on ? k : null)} />} />
          );
        })}
      </div>
    </>
  );
}
