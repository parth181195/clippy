import { useEffect } from 'react';
import { Pipette } from 'lucide-react';
import type { ClipDto } from '../../../electron/ipc-types';
import { Btn } from './Btn';
import { Kbd } from './Kbd';
import { contrast, formats, grade, parseHex, shades, type RGB } from '../lib/color';
import { relTime, sourceName } from '../lib/clipMeta';

const WHITE: RGB = [255, 255, 255];
const INK: RGB = [22, 22, 31];

export function ColorDetail({
  clip,
  onCopied,
  onPickAnother,
}: {
  clip: ClipDto;
  onCopied?: (label: string) => void;
  onBack?: () => void;
  onPickAnother?: () => void;
}) {
  const rgb = parseHex(clip.preview);
  const fmts = rgb ? formats(rgb) : [];

  async function copy(label: string, value: string) {
    await window.clippy.copyText(value);
    onCopied?.(`${label} ${value}`);
  }

  // 1–4 copy a format.
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      const i = Number(e.key) - 1;
      if (i >= 0 && i < fmts.length && !e.ctrlKey && !e.altKey) { e.preventDefault(); void copy(fmts[i][0], fmts[i][1]); }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  });

  if (!rgb) return <div className="cd-bad">“{clip.preview}” isn’t a hex colour.</div>;
  const onSwatch = contrast(rgb, WHITE) >= contrast(rgb, INK) ? '#FFFFFF' : '#16161F';
  const when = relTime(clip.createdAt);
  const app = sourceName(clip.sourceApp);

  return (
    <div className="cd">
      <div className="cd-sw" style={{ background: fmts[0][1], color: onSwatch }}>
        <div className="hex">{fmts[0][1]}</div>
        <div className="from">{app ? `from ${app} · ` : ''}{when === 'now' ? 'just now' : `${when} ago`}</div>
      </div>
      <div className="cd-body">
        <div className="col">
          <div className="lbl">COPY AS</div>
          <div className="fmts">
            {fmts.map(([k, v], i) => (
              <button key={k} type="button" className={`fmt ${i === 0 ? 'primary' : ''}`} onClick={() => void copy(k, v)}>
                <span className="k">{k}</span><span className="v">{v}</span><Kbd>{i + 1}</Kbd>
              </button>
            ))}
          </div>
          <div className="lbl">SHADES</div>
          <div className="shades">
            {shades(rgb).map((s) => (
              <button key={s.hex} type="button" className={s.self ? 'self' : ''} style={{ background: s.hex }} title={`Copy ${s.hex}`} onClick={() => void copy('HEX', s.hex)} />
            ))}
          </div>
        </div>
        <div className="col">
          <div className="lbl">CONTRAST</div>
          {([[WHITE, '#FFFFFF'], [INK, '#16161F']] as Array<[RGB, string]>).map(([bg, hex]) => {
            const r = contrast(rgb, bg);
            const g = grade(r);
            return (
              <div key={hex} className="ct">
                <span className="aa" style={{ background: hex, color: fmts[0][1] }}>Aa</span>
                <span className="ratio">{r.toFixed(1)} : 1</span>
                <span className="on">on {hex === '#FFFFFF' ? 'white' : 'ink'}</span>
                <span className="grow" />
                <span className={`g ${g === 'Fail' ? 'fail' : ''}`}>{g}</span>
              </div>
            );
          })}
          <span className="grow" />
          {onPickAnother && <div><Btn sm icon={Pipette} onClick={onPickAnother}>Pick another</Btn></div>}
        </div>
      </div>
      <style>{css}</style>
    </div>
  );
}

const css = `
  .cd { height: 100%; display: flex; }
  .cd-sw { width: 340px; flex-shrink: 0; display: flex; flex-direction: column; justify-content: flex-end; padding: 20px; box-sizing: border-box; }
  .cd-sw .hex { font: 600 30px var(--cm-mono); letter-spacing: 1px; }
  .cd-sw .from { font: 400 12px var(--cm-mono); opacity: .85; margin-top: 4px; }
  .cd-body { flex: 1; min-width: 0; padding: 16px 22px; box-sizing: border-box; display: grid; grid-template-columns: minmax(0, 1.3fr) minmax(0, 1fr); gap: 24px; }
  .cd .col { display: flex; flex-direction: column; gap: 8px; min-width: 0; }
  .cd .lbl { font: 600 10.5px var(--cm-mono); letter-spacing: 1px; color: var(--cm-text-secondary); }
  .cd .lbl + .shades, .cd .fmts + .lbl { margin-top: 6px; }
  .cd .fmts { display: grid; grid-template-columns: 1fr 1fr; gap: 8px; }
  .cd .fmt { display: flex; align-items: center; gap: 10px; padding: 10px 12px; border-radius: 10px; cursor: pointer; text-align: left;
    background: var(--cm-surface); border: 1px solid var(--cm-border-subtle); color: var(--cm-text); }
  .cd .fmt:hover { border-color: var(--cm-border-strong); }
  .cd .fmt.primary { background: var(--cm-surface-raised); border-color: var(--cm-acc-ink); box-shadow: 0 0 0 3px color-mix(in srgb, var(--cm-accent) 15%, transparent); }
  .cd .fmt .k { width: 42px; flex-shrink: 0; font: 600 10px var(--cm-mono); letter-spacing: .8px; color: var(--cm-text-secondary); }
  .cd .fmt .v { flex: 1; min-width: 0; font: 500 13px var(--cm-mono); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .cd .shades { display: flex; gap: 4px; height: 30px; }
  .cd .shades button { flex: 1; border-radius: 6px; border: none; cursor: pointer; }
  .cd .shades button.self { outline: 2px solid var(--cm-text); outline-offset: 1px; }
  .cd .ct { display: flex; align-items: center; gap: 12px; padding: 8px 12px; border-radius: 10px; border: 1px solid var(--cm-border-subtle); }
  .cd .ct .aa { width: 40px; height: 28px; border-radius: 6px; display: flex; align-items: center; justify-content: center; font-size: 15px; font-weight: 700; border: 1px solid var(--cm-border-subtle); }
  .cd .ct .ratio { font: 500 13px var(--cm-mono); color: var(--cm-text); }
  .cd .ct .on { font-size: 11.5px; color: var(--cm-text-secondary); }
  .cd .ct .g { font-size: 10.5px; font-weight: 600; letter-spacing: .4px; text-transform: uppercase; color: var(--cm-ok); }
  .cd .ct .g.fail { color: var(--cm-warn-text); }
  .cd .grow { flex: 1; }
  .cd-bad { height: 100%; display: flex; align-items: center; justify-content: center; color: var(--cm-text-secondary); font-size: 13px; }
`;
