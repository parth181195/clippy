import { useEffect, useState } from 'react';
import type { Settings } from '../../../../electron/ipc-types';
import { Switch } from '../Switch';
import { Kbd } from '../Kbd';
import { SetTitle, Tile } from './Tile';
import { Seg, TextInput } from './controls';

type Save = (patch: Partial<Settings>) => Promise<void>;

export const ACCENTS: Array<[string, string]> = [
  ['Coral', '#E95678'], ['Indigo', '#7C7CFF'], ['Teal', '#5BC0BE'], ['Violet', '#C792EA'], ['Bone', '#ECECF1'],
];
const LAYOUTS: Array<[string, string]> = [['cards', 'Cards'], ['spotlight', 'Spotlight'], ['sectioned', 'Sectioned'], ['mosaic', 'Mosaic']];
const THEMES: Array<[string, string, string]> = [
  ['auto', 'Auto', 'linear-gradient(135deg,#F5F5FA 50%,#16161F 50%)'], ['dark', 'Dark', '#16161F'], ['light', 'Light', '#F5F5FA'], ['oled', 'OLED', '#000'],
];

function LayoutThumb({ kind }: { kind: string }) {
  const b = 'lt-b';
  if (kind === 'cards') return <div className="lt-row">{[0, 1, 2, 3, 4].map((i) => <div key={i} className={b} />)}</div>;
  if (kind === 'spotlight') return <div className="lt-row"><div className={`${b} acc`} style={{ flex: 2.2 }} />{[0, 1, 2].map((i) => <div key={i} className={b} />)}</div>;
  if (kind === 'sectioned') return <div className="lt-sect">{[0, 1].map((c) => <div key={c}>{[0, 1, 2, 3].map((i) => <div key={i} className={b} style={{ height: 4 }} />)}</div>)}</div>;
  return <div className="lt-mosaic"><div className={b} style={{ gridRow: 'span 2' }} /><div className={b} /><div className={b} /><div className={b} style={{ gridRow: 'span 2' }} /><div className={b} /><div className={b} /></div>;
}

export function Appearance({ s, save }: { s: Settings; save: Save }) {
  const [hex, setHex] = useState(s.accent);
  useEffect(() => setHex(s.accent), [s.accent]);
  const validHex = /^#[0-9a-f]{6}$/i.test(hex.trim());

  // L cycles layouts while this section is open (the design's keycap hint).
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if ((e.key === 'l' || e.key === 'L') && !(e.target instanceof HTMLInputElement) && !e.ctrlKey) {
        const i = LAYOUTS.findIndex(([k]) => k === s.layout);
        void save({ layout: LAYOUTS[(i + 1) % LAYOUTS.length][0] });
      }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [s.layout, save]);

  return (
    <>
      <SetTitle title="Layout & appearance" desc="Changes apply live behind this panel." />
      <div className="appear">
        <Tile span={2} label="Layout" control={<Kbd>L</Kbd>}>
          <div className="pick">
            {LAYOUTS.map(([k, label]) => (
              <button key={k} type="button" className={`thumb ${s.layout === k ? 'on' : ''}`} onClick={() => save({ layout: k })}>
                <span className="box"><LayoutThumb kind={k} /></span>{label}
              </button>
            ))}
          </div>
        </Tile>
        <Tile span={2} label="Theme">
          <div className="pick">
            {THEMES.map(([k, label, bg]) => (
              <button key={k} type="button" className={`thumb theme ${s.theme === k ? 'on' : ''}`} onClick={() => save({ theme: k })}>
                <span className="box" style={{ background: bg }} />{label}
              </button>
            ))}
          </div>
        </Tile>
        <Tile span={2} label="Accent" hint="Stays legible on every theme — near-white accents switch to text ink where needed">
          <div className="accents">
            {ACCENTS.map(([name, c]) => (
              <button key={name} type="button" className={`sw ${s.accent.toLowerCase() === c.toLowerCase() ? 'on' : ''}`} onClick={() => save({ accent: c })} title={name}>
                <span style={{ background: c }} />{name}
              </button>
            ))}
            <span className="grow" />
            <TextInput w={118} h={30} mono value={hex} error={!validHex} aria-label="Custom accent hex"
              onChange={(e) => setHex(e.target.value)}
              onBlur={() => { if (validHex && hex.toLowerCase() !== s.accent.toLowerCase()) void save({ accent: hex.trim() }); }}
              onKeyDown={(e) => { if (e.key === 'Enter' && validHex) void save({ accent: hex.trim() }); }}
              right={<span className="chip" style={{ background: validHex ? hex : 'transparent' }} />} />
          </div>
        </Tile>
        <Tile span={2} label="Density" control={<Seg value={s.density} onChange={(v) => save({ density: v })} options={[['compact', 'Compact'], ['comfortable', 'Comfortable'], ['spacious', 'Spacious']]} />} />
        <Tile span={2} label="Position" hint="Where the panel docks"
          control={<Seg value={s.panelPosition} onChange={(v) => save({ panelPosition: v })} options={[['bottom', 'Bottom'], ['top', 'Top'], ['left', 'Left'], ['right', 'Right']]} />} />
        <Tile span={2} label="Translucent panel" hint="See-through panel background"
          control={<Switch checked={s.windowTransparent} onCheckedChange={(v) => save({ windowTransparent: v })} />} />
      </div>
      <style>{`
        .appear { display: grid; grid-template-columns: repeat(6, minmax(0, 1fr)); gap: 10px; }
        .appear .pick { display: flex; gap: 10px; justify-content: space-between; }
        .appear .thumb { flex: 1; display: flex; flex-direction: column; align-items: center; gap: 6px; background: none; border: none; cursor: pointer;
          font: 500 11.5px var(--cm-font); color: var(--cm-text-secondary); padding: 0; }
        .appear .thumb.on { color: var(--cm-text); }
        .appear .thumb .box { width: 100%; max-width: 118px; height: 58px; padding: 8px; box-sizing: border-box; border-radius: 9px;
          background: var(--cm-surface-sunken); border: 1.5px solid var(--cm-border-subtle); }
        .appear .thumb.theme .box { border-color: var(--cm-border-strong); }
        .appear .thumb.on .box { border-color: var(--cm-acc-ink); box-shadow: 0 0 0 3px color-mix(in srgb, var(--cm-accent) 15%, transparent); }
        .appear .thumb:focus-visible { outline: none; }
        .appear .thumb:focus-visible .box { box-shadow: var(--cm-ring); }
        .appear .lt-b { background: var(--cm-text-tertiary); border-radius: 2px; flex: 1; }
        .appear .lt-b.acc { background: var(--cm-acc-ink); }
        .appear .lt-row { display: flex; gap: 3px; height: 100%; }
        .appear .lt-sect { display: grid; grid-template-columns: 1fr 1fr; gap: 4px; height: 100%; }
        .appear .lt-sect > div { display: flex; flex-direction: column; gap: 3px; }
        .appear .lt-mosaic { display: grid; grid-template-columns: 2fr 1fr 2fr 1fr; grid-template-rows: 1fr 1fr; gap: 3px; height: 100%; }
        .appear .accents { display: flex; align-items: center; gap: 10px; }
        .appear .accents .grow { flex: 1; }
        .appear .sw { display: flex; flex-direction: column; align-items: center; gap: 5px; background: none; border: none; cursor: pointer; padding: 0;
          font: 500 10.5px var(--cm-font); color: var(--cm-text-secondary); }
        .appear .sw span { width: 28px; height: 28px; border-radius: 14px; box-shadow: inset 0 0 0 1px rgba(0,0,0,.15); }
        .appear .sw.on span { box-shadow: 0 0 0 2px var(--cm-bg), 0 0 0 4px var(--cm-acc-ink); }
        .appear .sw:focus-visible { outline: none; }
        .appear .sw:focus-visible span { box-shadow: var(--cm-ring); }
        .appear .chip { width: 14px; height: 14px; border-radius: 4px; flex-shrink: 0; box-shadow: inset 0 0 0 1px rgba(128,128,128,.4); }
      `}</style>
    </>
  );
}
