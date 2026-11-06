import { useEffect, useRef, useState, type DragEvent, type ReactNode } from 'react';
import { AlertTriangle, Check, File as FileIcon, KeyRound, Shield, Trash2, Upload, X } from 'lucide-react';
import type { ImportParseResult, ImportPreviewItem } from '../../../../electron/ipc-types';
import { Badge, Monogram } from '../Badge';
import { Btn } from '../Btn';
import { Kbd } from '../Kbd';
import { Spin } from '../Mark';
import { issuerColor } from '../../lib/issuers';
import { fmtBytes } from '../../lib/clipMeta';

type Picked = { name: string; size: number; content: string; path: string | null };
type Step =
  | { s: 'choose'; error?: 'share-link' | 'unrecognised' | 'empty' | 'no-keyring' | 'failed'; message?: string; link?: string; file?: Picked }
  | { s: 'password'; file: Picked; wrong?: boolean }
  | { s: 'decrypting'; file: Picked; startedAt: number }
  | { s: 'review'; file: Picked; token: string; items: ImportPreviewItem[]; trashed: number; invalid: number; picked: Set<string> }
  | { s: 'done'; token: string; imported: number; path: string | null };

const STEPS = ['Choose export', 'Unlock', 'Review', 'Done'];
const stepNo = (s: Step['s']) => ({ choose: 1, password: 2, decrypting: 2, review: 3, done: 4 })[s];

/** Ente Auth import: choose → unlock (encrypted only) → review → done. */
export function ImportFlow({ onOpenCodes, onCancel }: { onOpenCodes: () => void; onCancel: () => void }) {
  const [step, setStep] = useState<Step>({ s: 'choose' });
  const [password, setPassword] = useState('');
  const [deleted, setDeleted] = useState(false);
  const [tick, setTick] = useState(0);
  const pwRef = useRef<HTMLInputElement>(null);
  const job = useRef(0); // ignore results of a cancelled decrypt

  useEffect(() => { if (step.s === 'password') pwRef.current?.focus(); }, [step.s]);
  useEffect(() => {
    if (step.s !== 'decrypting') return;
    const t = window.setInterval(() => setTick((n) => n + 1), 250);
    return () => window.clearInterval(t);
  }, [step.s]);
  // Leaving mid-review drops the staged plaintext in main.
  const tokenRef = useRef<string | null>(null);
  useEffect(() => () => { if (tokenRef.current) void window.clippy.codesImportCancel(tokenRef.current); }, []);

  function handle(file: Picked, r: ImportParseResult) {
    if (r.ok) {
      tokenRef.current = r.token;
      const picked = new Set(r.items.filter((i) => !i.duplicate).map((i) => i.key));
      setStep({ s: 'review', file, token: r.token, items: r.items, trashed: r.trashedSkipped, invalid: r.invalidSkipped, picked });
    } else if (r.error === 'needs-password') {
      setStep({ s: 'password', file });
    } else if (r.error === 'wrong-password') {
      setStep({ s: 'password', file, wrong: true });
    } else {
      setStep({ s: 'choose', error: r.error, message: r.message, file, link: r.error === 'share-link' ? file.content.trim() : undefined });
    }
  }

  async function parse(file: Picked, pw?: string) {
    const my = ++job.current;
    if (pw) setStep({ s: 'decrypting', file, startedAt: Date.now() });
    const r = await window.clippy.codesImportParse({ name: file.name, content: file.content, password: pw, path: file.path });
    if (my !== job.current) return;
    handle(file, r);
  }

  async function pick(f: File) {
    if (f.size > 4 * 1024 * 1024) {
      setStep({ s: 'choose', error: 'unrecognised', message: 'That file is too large to be an Ente Auth export.', file: { name: f.name, size: f.size, content: '', path: null } });
      return;
    }
    await parse({ name: f.name, size: f.size, content: await f.text(), path: window.clippy.pathForFile(f) });
  }

  /** Main owns the chooser, so the panel stays up while it's open (and it can't be orphaned). */
  async function browse() {
    const f = await window.clippy.codesChooseFile();
    if (!f) return;
    if ('tooLarge' in f) {
      setStep({ s: 'choose', error: 'unrecognised', message: 'That file is too large to be an Ente Auth export.', file: { name: f.name, size: f.size, content: '', path: f.path } });
      return;
    }
    await parse(f);
  }

  function onDrop(e: DragEvent) {
    e.preventDefault();
    const f = e.dataTransfer.files[0];
    if (f) void pick(f);
  }

  // Step 1 accepts a pasted link or export text too (Ctrl V anywhere).
  useEffect(() => {
    if (step.s !== 'choose') return;
    const onPaste = (e: ClipboardEvent) => {
      const text = e.clipboardData?.getData('text/plain');
      if (!text || (e.target instanceof HTMLInputElement && e.target.type !== 'file')) return;
      e.preventDefault();
      void parse({ name: 'pasted text', size: text.length, content: text, path: null });
    };
    window.addEventListener('paste', onPaste);
    return () => window.removeEventListener('paste', onPaste);
  }, [step.s]);

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape') {
        e.preventDefault();
        e.stopPropagation();
        if (step.s === 'decrypting') { job.current++; setStep({ s: 'password', file: step.file }); }
        else if (step.s === 'password' || step.s === 'review') setStep({ s: 'choose' });
        else onCancel();
      } else if ((e.key === 'o' || e.key === 'O') && step.s === 'choose' && !(e.target instanceof HTMLInputElement)) {
        e.preventDefault();
        void browse();
      } else if (e.key === 'Enter' && step.s === 'review') {
        e.preventDefault();
        void commit();
      } else if (e.key === 'Enter' && step.s === 'done') {
        e.preventDefault();
        onOpenCodes();
      }
    };
    window.addEventListener('keydown', onKey, true);
    return () => window.removeEventListener('keydown', onKey, true);
  });

  async function commit() {
    if (step.s !== 'review') return;
    const r = await window.clippy.codesImportCommit(step.token, [...step.picked]);
    if (r.ok) setStep({ s: 'done', token: step.token, imported: r.imported, path: step.file.path });
    else setStep({ s: 'choose', error: 'failed', message: r.error });
  }

  let body: ReactNode;
  if (step.s === 'choose') {
    body = (
      <>
        <H title="Choose your Ente Auth export" sub={step.error ? undefined : 'In Ente Auth: Settings → Data → Export codes. Encrypted exports are recommended.'} />
        {step.error === 'share-link' ? (
          <div className="col">
            <div className="link-input error"><span>{step.link}</span><button type="button" onClick={() => setStep({ s: 'choose' })} aria-label="Clear"><X size={13} /></button></div>
            <Warn title="Share links can’t be imported">
              Ente share links carry only temporary codes that expire within minutes — not the secret. Export from the app instead: <b>Settings → Data → Export codes</b>.
            </Warn>
          </div>
        ) : step.error ? (
          <div className="col">
            {step.file && <FileChip name={step.file.name} meta={fmtBytes(step.file.size)} bad onClear={() => setStep({ s: 'choose' })} />}
            <Warn title={step.error === 'unrecognised' ? 'Unrecognised file' : step.error === 'no-keyring' ? 'No system keyring' : step.error === 'empty' ? 'No codes in this export' : 'Import failed'}>
              {step.error === 'unrecognised'
                ? <>This doesn’t look like an Ente Auth export. Expected a <code>.json</code> with an <code>encryptedData</code> field, or a <code>.txt</code> of otpauth:// lines.</>
                : step.message}
            </Warn>
            <Btn sm icon={Upload} onClick={() => void browse()}>Choose another file</Btn>
          </div>
        ) : (
          <div className="choose">
            <div className="drop" onDragOver={(e) => e.preventDefault()} onDrop={onDrop} onClick={() => void browse()}>
              <Upload size={22} strokeWidth={1.6} />
              <span className="big">Drop <code>ente-auth-codes.json</code> or <em>browse</em></span>
              <span className="small">Accepts .json (encrypted) and .txt (plain) · or paste a link <Kbd>O</Kbd></span>
            </div>
            <div className="kinds">
              <div className="kind"><FileIcon size={15} strokeWidth={1.6} /><div><b>Encrypted .json</b><span>Password-protected · recommended</span></div><Badge type="2fa" label="best" /></div>
              <div className="kind"><FileIcon size={15} strokeWidth={1.6} /><div><b>Plain .txt</b><span>otpauth:// lines · delete it after import</span></div></div>
            </div>
          </div>
        )}
      </>
    );
  } else if (step.s === 'password' || step.s === 'decrypting') {
    const decrypting = step.s === 'decrypting';
    const secs = decrypting ? Math.floor((Date.now() - step.startedAt) / 1000) : 0;
    void tick;
    body = decrypting ? (
      <>
        <H title="Decrypting…" sub="Deriving the key with Argon2id. This is deliberately slow — a few seconds keeps brute-force attacks expensive." />
        <div className="decrypt">
          <div className="line"><Spin size={14} /><span>{step.file.name}</span><span className="grow" />{secs}s</div>
          <div className="bar"><div /></div>
          <span><Btn sm kind="ghost" kbd="Esc" onClick={() => { job.current++; setStep({ s: 'password', file: step.file }); }}>Cancel</Btn></span>
        </div>
      </>
    ) : (
      <>
        <H title="Unlock the export" sub="Use the export password you set in Ente — not your Ente account password." />
        <div className="col">
          <FileChip name={step.file.name} meta={`${fmtBytes(step.file.size)} · encrypted`} onClear={() => setStep({ s: 'choose' })} />
          <form className="pw" onSubmit={(e) => { e.preventDefault(); if (password) void parse(step.file, password); }}>
            <label className={`input ${step.wrong ? 'error' : ''}`}>
              <KeyRound size={14} strokeWidth={1.8} />
              <input ref={pwRef} type="password" value={password} onChange={(e) => setPassword(e.target.value)} placeholder="Export password" autoComplete="off" />
            </label>
            <Btn kind="primary" kbd="↵" type="submit" disabled={!password}>Decrypt</Btn>
          </form>
          {step.wrong && <span className="err"><AlertTriangle size={14} strokeWidth={1.8} />Wrong password — the export couldn’t be decrypted. Try again.</span>}
        </div>
      </>
    );
  } else if (step.s === 'review') {
    const n = step.picked.size;
    const dup = step.items.filter((i) => i.duplicate).length;
    const toggle = (k: string) => setStep({ ...step, picked: new Set(step.picked.has(k) ? [...step.picked].filter((x) => x !== k) : [...step.picked, k]) });
    const selectable = step.items.filter((i) => !i.duplicate).map((i) => i.key);
    body = (
      <>
        <div className="review-head">
          <span className="t">Review</span>
          <span className="sum">
            <b>{step.items.length} codes</b>
            {step.trashed > 0 && <> · {step.trashed} in Ente’s trash skipped</>}
            {dup > 0 && <> · {dup} already in Clippy</>}
            {step.invalid > 0 && <> · {step.invalid} unreadable skipped</>}
          </span>
          <span className="grow" />
          <Btn sm kind="ghost" onClick={() => setStep({ ...step, picked: new Set(n === selectable.length ? [] : selectable) })}>
            {n === selectable.length ? 'Select none' : 'Select all'}
          </Btn>
          <Btn sm kind="primary" kbd="↵" disabled={n === 0} onClick={() => void commit()}>Import {n} code{n === 1 ? '' : 's'}</Btn>
        </div>
        <div className="review-grid">
          {step.items.map((i) => (
            <button key={i.key} type="button" className={`ri ${i.duplicate ? 'dup' : ''}`} disabled={i.duplicate} onClick={() => toggle(i.key)}>
              <span className={`cb ${step.picked.has(i.key) ? 'on' : ''}`}>{step.picked.has(i.key) && <Check size={10} strokeWidth={3} />}</span>
              <Monogram name={i.issuer || '?'} color={issuerColor(i.issuer)} size={20} />
              <span className="iss">{i.issuer || 'Unnamed'}</span>
              <span className="acct">{i.account}</span>
              {i.duplicate ? <span className="note">already in Clippy</span> : i.tags.slice(0, 1).map((t) => <span key={t} className="tag">{t}</span>)}
            </button>
          ))}
        </div>
      </>
    );
  } else {
    body = (
      <div className="fin">
        <span className="ok"><Check size={28} strokeWidth={2.6} /></span>
        <div>
          <div className="t">{step.imported} code{step.imported === 1 ? '' : 's'} imported</div>
          <div className="sub">
            Pinned issuers kept their Ente order.
            {step.path && !deleted && ' The export file still contains your secrets — delete it now that it’s imported.'}
            {deleted && ' The export file was deleted.'}
          </div>
          <div className="btns">
            <Btn kind="primary" kbd="↵" icon={Shield} onClick={onOpenCodes}>Open codes</Btn>
            {step.path && !deleted && (
              <Btn kind="danger" icon={Trash2} onClick={async () => setDeleted(await window.clippy.codesDeleteImportFile(step.token))}>Delete export file</Btn>
            )}
          </div>
        </div>
      </div>
    );
  }

  const cur = stepNo(step.s);
  return (
    <div className="imp">
      <div className="stepper">
        <div className="brand"><Monogram name="Ente" color="#8E5CF7" size={22} /><span>Import from Ente Auth</span></div>
        {STEPS.map((label, i) => {
          const n = i + 1;
          const st = n < cur ? 'done' : n === cur ? 'cur' : 'todo';
          return <div key={label} className={`st ${st}`}><span className="n">{st === 'done' ? <Check size={11} strokeWidth={3} /> : n}</span>{label}</div>;
        })}
      </div>
      <div className="imp-body">{body}</div>
      <style>{css}</style>
    </div>
  );
}

function H({ title, sub }: { title: string; sub?: string }) {
  return <div className="h"><div className="t">{title}</div>{sub && <div className="sub">{sub}</div>}</div>;
}

function FileChip({ name, meta, bad, onClear }: { name: string; meta: string; bad?: boolean; onClear: () => void }) {
  return (
    <span className={`filechip ${bad ? 'bad' : ''}`}>
      <FileIcon size={16} strokeWidth={1.6} /><span className="name">{name}</span><span className="meta">{meta}</span>
      <button type="button" onClick={onClear} aria-label="Remove"><X size={13} /></button>
    </span>
  );
}

function Warn({ title, children }: { title: string; children: ReactNode }) {
  return (
    <div className="warn">
      <AlertTriangle size={16} strokeWidth={1.8} />
      <div><div className="t">{title}</div><div className="sub">{children}</div></div>
    </div>
  );
}

const css = `
  .imp { height: 100%; display: flex; }
  .imp .stepper { width: 220px; flex-shrink: 0; padding: 16px 18px; box-sizing: border-box; border-right: 1px solid var(--cm-border-subtle); display: flex; flex-direction: column; gap: 4px; }
  .imp .stepper .brand { display: flex; align-items: center; gap: 8px; margin-bottom: 10px; font-size: 13px; font-weight: 600; }
  .imp .st { display: flex; align-items: center; gap: 10px; height: 30px; font-size: 12.5px; font-weight: 500; color: var(--cm-text-tertiary); }
  .imp .st.cur { color: var(--cm-text); }
  .imp .st.done { color: var(--cm-text-secondary); }
  .imp .st .n { width: 20px; height: 20px; border-radius: 10px; box-sizing: border-box; display: flex; align-items: center; justify-content: center;
    font: 600 10.5px var(--cm-mono); border: 1px solid var(--cm-border-strong); color: var(--cm-text-tertiary); }
  .imp .st.cur .n { background: var(--cm-accent); border-color: var(--cm-acc-ink); color: var(--cm-on-acc); }
  .imp .st.done .n { background: color-mix(in srgb, var(--cm-ok) 13%, transparent); border-color: color-mix(in srgb, var(--cm-ok) 33%, transparent); color: var(--cm-ok); }
  .imp-body { flex: 1; min-width: 0; padding: 16px 24px; box-sizing: border-box; overflow: hidden; }
  .imp .h { margin-bottom: 12px; }
  .imp .h .t, .imp .review-head .t, .imp .fin .t { font-size: 16px; font-weight: 600; letter-spacing: -.2px; }
  .imp .h .sub, .imp .fin .sub { font-size: 12.5px; color: var(--cm-text-secondary); margin-top: 4px; line-height: 1.5; }
  .imp code { font-family: var(--cm-mono); font-size: .95em; }
  .imp .col { display: flex; flex-direction: column; gap: 12px; align-items: flex-start; }
  .imp .choose { display: flex; gap: 12px; align-items: stretch; }
  .imp .drop { flex: 1; max-width: 560px; height: 120px; border-radius: 14px; box-sizing: border-box; cursor: pointer;
    border: 1.5px dashed var(--cm-acc-ink); background: color-mix(in srgb, var(--cm-accent) 5%, transparent);
    display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 8px; color: var(--cm-acc-ink); }
  .imp .drop:hover { background: color-mix(in srgb, var(--cm-accent) 9%, transparent); }
  .imp .drop .big { font-size: 13.5px; font-weight: 500; color: var(--cm-text); }
  .imp .drop em { font-style: normal; color: var(--cm-acc-ink); }
  .imp .drop .small { display: flex; align-items: center; gap: 6px; font-size: 11.5px; color: var(--cm-text-secondary); }
  .imp .kinds { width: 340px; display: flex; flex-direction: column; gap: 8px; }
  .imp .kind { flex: 1; display: flex; align-items: center; gap: 10px; padding: 0 12px; border-radius: 10px; border: 1px solid var(--cm-border-subtle); background: var(--cm-surface); color: var(--cm-text-secondary); }
  .imp .kind div { flex: 1; display: flex; flex-direction: column; }
  .imp .kind b { font-size: 12.5px; font-weight: 500; color: var(--cm-text); }
  .imp .kind span { font-size: 11px; }
  .imp .link-input { width: 720px; max-width: 100%; height: 34px; display: flex; align-items: center; gap: 8px; padding: 0 11px; box-sizing: border-box; border-radius: 9px;
    background: var(--cm-surface-sunken); border: 1px solid var(--cm-warn); font: 400 13px var(--cm-mono); color: var(--cm-text); }
  .imp .link-input span { flex: 1; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .imp .link-input button, .imp .filechip button { background: none; border: none; color: var(--cm-text-secondary); cursor: pointer; display: flex; padding: 2px; }
  .imp .warn { display: flex; gap: 12px; padding: 12px 14px; border-radius: 12px; max-width: 720px; box-sizing: border-box;
    background: color-mix(in srgb, var(--cm-warn) 8%, transparent); border: 1px solid color-mix(in srgb, var(--cm-warn) 33%, transparent); color: var(--cm-warn-text); }
  .imp .warn .t { font-size: 13px; font-weight: 600; }
  .imp .warn .sub { font-size: 12.5px; line-height: 1.5; color: var(--cm-text-secondary); margin-top: 3px; }
  .imp .warn b { color: var(--cm-text); font-weight: 500; }
  .imp .filechip { display: inline-flex; align-items: center; gap: 10px; height: 40px; padding: 0 12px; border-radius: 10px; background: var(--cm-surface-raised); border: 1px solid var(--cm-border-strong); color: var(--cm-text-secondary); }
  .imp .filechip.bad { border-color: color-mix(in srgb, var(--cm-warn) 53%, transparent); color: var(--cm-warn-text); }
  .imp .filechip .name { font: 500 13px var(--cm-mono); color: var(--cm-text); }
  .imp .filechip .meta { font: 400 11.5px var(--cm-mono); }
  .imp .pw { display: flex; gap: 8px; width: 560px; max-width: 100%; }
  .imp .input { flex: 1; display: flex; align-items: center; gap: 8px; height: 34px; padding: 0 11px; box-sizing: border-box; border-radius: 9px;
    background: var(--cm-surface-sunken); border: 1px solid var(--cm-border-subtle); color: var(--cm-text-secondary); }
  .imp .input:focus-within { border-color: var(--cm-acc-ink); box-shadow: 0 0 0 3px color-mix(in srgb, var(--cm-accent) 16%, transparent); }
  .imp .input.error { border-color: var(--cm-warn); }
  .imp .input input { flex: 1; min-width: 0; background: transparent; border: none; outline: none; color: var(--cm-text); font: 400 13px var(--cm-font); }
  .imp .err { display: flex; align-items: center; gap: 6px; font-size: 12.5px; font-weight: 500; color: var(--cm-warn-text); }
  .imp .decrypt { width: 560px; max-width: 100%; display: flex; flex-direction: column; gap: 10px; }
  .imp .decrypt .line { display: flex; align-items: center; gap: 10px; font: 500 12.5px var(--cm-mono); color: var(--cm-text-secondary); }
  .imp .decrypt .grow { flex: 1; }
  .imp .decrypt .bar { height: 4px; border-radius: 2px; background: var(--cm-surface-raised); overflow: hidden; position: relative; }
  .imp .decrypt .bar div { position: absolute; top: 0; bottom: 0; width: 40%; background: var(--cm-accent); border-radius: 2px; animation: imp-slide 1.4s ease-in-out infinite; }
  @keyframes imp-slide { from { left: -40%; } to { left: 100%; } }
  .imp .review-head { display: flex; align-items: center; gap: 12px; margin-bottom: 10px; }
  .imp .review-head .sum { font-size: 12.5px; font-weight: 500; color: var(--cm-text-secondary); }
  .imp .review-head .sum b { color: var(--cm-text); font-weight: 600; }
  .imp .review-head .grow { flex: 1; }
  .imp .review-grid { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 6px; max-height: 210px; overflow-y: auto; }
  .imp .ri { display: flex; align-items: center; gap: 10px; height: 38px; padding: 0 10px; border-radius: 9px; box-sizing: border-box; cursor: pointer; text-align: left;
    background: var(--cm-surface); border: 1px solid var(--cm-border-subtle); font-family: var(--cm-font); color: var(--cm-text); }
  .imp .ri:hover:not(:disabled) { border-color: var(--cm-border-strong); }
  .imp .ri.dup { opacity: .55; cursor: default; }
  .imp .ri .cb { width: 16px; height: 16px; border-radius: 4px; box-sizing: border-box; flex-shrink: 0; display: flex; align-items: center; justify-content: center;
    border: 1.5px solid var(--cm-border-strong); color: var(--cm-on-acc); }
  .imp .ri .cb.on { background: var(--cm-accent); border-color: var(--cm-acc-ink); }
  .imp .ri .iss { font-size: 12.5px; font-weight: 500; width: 90px; flex-shrink: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .imp .ri .acct { flex: 1; min-width: 0; font-size: 11.5px; color: var(--cm-text-secondary); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .imp .ri .note { font-size: 10.5px; font-weight: 500; color: var(--cm-text-secondary); }
  .imp .ri .tag { height: 18px; padding: 0 6px; border-radius: 5px; border: 1px solid var(--cm-border-strong); font-size: 10.5px; color: var(--cm-text-secondary); display: inline-flex; align-items: center; }
  .imp .fin { height: 100%; display: flex; align-items: center; gap: 18px; }
  .imp .fin .ok { width: 56px; height: 56px; border-radius: 28px; flex-shrink: 0; display: flex; align-items: center; justify-content: center;
    color: var(--cm-ok); background: color-mix(in srgb, var(--cm-ok) 13%, transparent); }
  .imp .fin .t { font-size: 20px; letter-spacing: -.3px; }
  .imp .fin .sub { max-width: 560px; }
  .imp .fin .btns { display: flex; gap: 8px; margin-top: 12px; }
`;
