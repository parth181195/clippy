import { useEffect, useRef, useState } from 'react';
import { AlertTriangle, KeyRound, Plus } from 'lucide-react';
import type { CodeInput } from '../../../../electron/ipc-types';
import { Monogram } from '../Badge';
import { Btn } from '../Btn';
import { Ring } from './CodesView';
import { groupCode, issuerColor } from '../../lib/issuers';

type Preview = Awaited<ReturnType<typeof window.clippy.codesPreviewUri>>;

/** Add a code from an otpauth:// link (live preview) or from typed-in fields. */
export function AddCode({ onAdded, onCancel }: { onAdded: () => void; onCancel: () => void }) {
  const [uri, setUri] = useState('');
  const [preview, setPreview] = useState<Preview | null>(null);
  const [f, setF] = useState<CodeInput>({ issuer: '', account: '', secret: '', kind: 'totp', algorithm: 'SHA1', digits: 6, period: 30 });
  const [error, setError] = useState<string | null>(null);
  const uriRef = useRef<HTMLInputElement>(null);

  useEffect(() => { uriRef.current?.focus(); }, []);
  // Re-parse the link as it's typed, and re-tick the preview's code each second.
  useEffect(() => {
    if (!uri.trim()) { setPreview(null); return; }
    let alive = true;
    const run = () => window.clippy.codesPreviewUri(uri).then((p) => { if (alive) setPreview(p); });
    void run();
    const t = window.setInterval(run, 1000);
    return () => { alive = false; window.clearInterval(t); };
  }, [uri]);

  async function add(req: { uri?: string; input?: CodeInput }) {
    setError(null);
    const r = await window.clippy.codesAdd(req);
    if (r.ok) onAdded(); else setError(r.error);
  }
  const manualReady = f.issuer.trim() !== '' && f.secret.trim() !== '';
  const set = <K extends keyof CodeInput>(k: K, v: CodeInput[K]) => setF((x) => ({ ...x, [k]: v }));

  return (
    <div className="addc" onKeyDown={(e) => { if (e.key === 'Escape') { e.stopPropagation(); onCancel(); } }}>
      <form onSubmit={(e) => { e.preventDefault(); if (preview?.ok) void add({ uri }); }}>
        <div className="lbl">PASTE AN OTPAUTH:// LINK</div>
        <label className={`input ${preview && !preview.ok ? 'error' : ''}`}>
          <input ref={uriRef} className="mono" value={uri} onChange={(e) => setUri(e.target.value)} placeholder="otpauth://totp/GitHub:you?secret=…&issuer=GitHub" spellCheck={false} />
        </label>
        {preview?.ok && (
          <div className="pv">
            <Monogram name={preview.issuer || '?'} color={issuerColor(preview.issuer)} size={32} />
            <div className="who">
              <div className="iss">{preview.issuer}{preview.account && <span> · {preview.account}</span>}</div>
              <div className="meta">{preview.kind.toUpperCase()} · {preview.digits} digits{preview.kind !== 'hotp' && ` · ${preview.period} s`} · {preview.algorithm}</div>
            </div>
            <span className="code">{groupCode(preview.code)}</span>
            {preview.kind !== 'hotp' && <Ring remaining={preview.remaining} period={preview.period} />}
          </div>
        )}
        {preview && !preview.ok && <div className="err"><AlertTriangle size={14} strokeWidth={1.8} />{preview.error}</div>}
        <div className="btns">
          <Btn kind="primary" kbd="↵" icon={Plus} type="submit" disabled={!preview?.ok}>Add code</Btn>
          <Btn kind="ghost" kbd="Esc" onClick={onCancel}>Cancel</Btn>
        </div>
        {error && <div className="err"><AlertTriangle size={14} strokeWidth={1.8} />{error}</div>}
      </form>
      <div className="rule" />
      <form onSubmit={(e) => { e.preventDefault(); if (manualReady) void add({ input: f }); }}>
        <div className="lbl">OR ENTER THE SECRET</div>
        <div className="fields">
          <div className="row">
            <label className="input"><input value={f.issuer} onChange={(e) => set('issuer', e.target.value)} placeholder="Issuer" /></label>
            <label className="input"><input value={f.account} onChange={(e) => set('account', e.target.value)} placeholder="Account" /></label>
          </div>
          <label className="input"><KeyRound size={14} strokeWidth={1.8} /><input className="mono" value={f.secret} onChange={(e) => set('secret', e.target.value)} placeholder="Secret key (base32)" spellCheck={false} autoComplete="off" /></label>
          <div className="row opts">
            <span className="seg">
              {(['totp', 'hotp', 'steam'] as const).map((k) => (
                <button key={k} type="button" className={f.kind === k ? 'on' : ''}
                  onClick={() => setF((x) => ({ ...x, kind: k, digits: k === 'steam' ? 5 : x.digits === 5 ? 6 : x.digits }))}>
                  {k === 'totp' ? 'TOTP' : k === 'hotp' ? 'HOTP' : 'Steam'}
                </button>
              ))}
            </span>
            <select value={f.digits} disabled={f.kind === 'steam'} onChange={(e) => set('digits', Number(e.target.value))}>
              {[6, 7, 8].map((d) => <option key={d} value={d}>{d} digits</option>)}
              {f.kind === 'steam' && <option value={5}>5 chars</option>}
            </select>
            <select value={f.period} disabled={f.kind === 'hotp'} onChange={(e) => set('period', Number(e.target.value))}>
              {[30, 60].map((p) => <option key={p} value={p}>{p} s</option>)}
            </select>
            <select value={f.algorithm} disabled={f.kind === 'steam'} onChange={(e) => set('algorithm', e.target.value as CodeInput['algorithm'])}>
              {['SHA1', 'SHA256', 'SHA512'].map((a) => <option key={a} value={a}>{a}</option>)}
            </select>
            <span className="grow" />
            <Btn type="submit" icon={Plus} disabled={!manualReady}>Add</Btn>
          </div>
        </div>
      </form>
      <style>{css}</style>
    </div>
  );
}

const css = `
  .addc { height: 100%; display: grid; grid-template-columns: minmax(0, 1.1fr) 1px minmax(0, 1fr); gap: 24px; padding: 16px 22px; box-sizing: border-box; }
  .addc .rule { background: var(--cm-border-subtle); }
  .addc .lbl { font: 600 10.5px var(--cm-mono); letter-spacing: 1px; color: var(--cm-text-secondary); margin-bottom: 8px; }
  .addc .input { display: flex; align-items: center; gap: 8px; flex: 1; height: 34px; padding: 0 11px; box-sizing: border-box; border-radius: 9px;
    background: var(--cm-surface-sunken); border: 1px solid var(--cm-border-subtle); color: var(--cm-text-secondary); }
  :root[data-theme='light'] .addc .input { background: #fff; }
  .addc .input:focus-within { border-color: var(--cm-acc-ink); box-shadow: 0 0 0 3px color-mix(in srgb, var(--cm-accent) 16%, transparent); }
  .addc .input.error { border-color: var(--cm-warn); }
  .addc input { flex: 1; min-width: 0; background: transparent; border: none; outline: none; color: var(--cm-text); font: 400 13px var(--cm-font); }
  .addc input.mono { font-family: var(--cm-mono); }
  .addc .pv { margin-top: 12px; display: flex; align-items: center; gap: 12px; padding: 12px 14px; border-radius: 12px; background: var(--cm-surface);
    border: 1px solid color-mix(in srgb, var(--cm-ok) 33%, transparent); }
  .addc .pv .who { flex: 1; min-width: 0; }
  .addc .pv .iss { font-size: 13px; font-weight: 600; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .addc .pv .iss span { font-weight: 400; color: var(--cm-text-secondary); }
  .addc .pv .meta { font: 400 11px var(--cm-mono); color: var(--cm-text-secondary); margin-top: 3px; }
  .addc .pv .code { font: 600 22px var(--cm-mono); letter-spacing: 2px; }
  .addc .btns { display: flex; gap: 8px; margin-top: 12px; }
  .addc .err { display: flex; align-items: center; gap: 6px; margin-top: 10px; font-size: 12.5px; font-weight: 500; color: var(--cm-warn-text); }
  .addc .fields { display: flex; flex-direction: column; gap: 8px; }
  .addc .row { display: flex; gap: 8px; align-items: center; }
  .addc .grow { flex: 1; }
  .addc .seg { display: inline-flex; padding: 2px; border-radius: 9px; background: var(--cm-surface-sunken); border: 1px solid var(--cm-border-subtle); }
  .addc .seg button { height: 26px; padding: 0 11px; border-radius: 7px; border: none; background: transparent; color: var(--cm-text-secondary); font: 500 12px var(--cm-font); cursor: pointer; }
  .addc .seg button.on { background: var(--cm-surface-raised); color: var(--cm-text); box-shadow: 0 0 0 1px var(--cm-border-strong); }
  .addc select { height: 30px; padding: 0 8px; border-radius: 8px; background: var(--cm-surface-raised); border: 1px solid var(--cm-border-strong); color: var(--cm-text); font: 500 12.5px var(--cm-font); }
  .addc select:disabled { opacity: .45; }
`;
