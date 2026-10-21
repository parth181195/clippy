import { useEffect, useRef } from 'react';
import { Check, Eye, EyeOff, Pin, Plus, RefreshCw, Shield, ShieldCheck, Upload } from 'lucide-react';
import type { CodeDto, CodeNow } from '../../../../electron/ipc-types';
import { Badge, Monogram } from '../Badge';
import { Btn } from '../Btn';
import { EmptyState } from '../EmptyState';
import { groupCode, issuerColor } from '../../lib/issuers';
import { sourceName } from '../../lib/clipMeta';
import { wheelToHorizontal } from '../../layouts/types';

export interface PastedState {
  id: number;
  app: string | null;
  clearsAt: number | null;
}

/** Countdown ring for one TOTP period; turns warn in the last 5 s. */
export function Ring({ remaining, period, size = 24 }: { remaining: number; period: number; size?: number }) {
  const r = 9;
  const c = 2 * Math.PI * r;
  const low = remaining <= 5;
  return (
    <span className={`cm-ring ${low ? 'low' : ''}`} style={{ width: size, height: size }}>
      <svg width={size} height={size} viewBox="0 0 24 24" aria-hidden>
        <circle cx="12" cy="12" r={r} fill="none" stroke="var(--cm-border-strong)" strokeWidth="2.5" />
        <circle cx="12" cy="12" r={r} fill="none" stroke="currentColor" strokeWidth="2.5" strokeLinecap="round"
          strokeDasharray={c} strokeDashoffset={c * (1 - remaining / period)} transform="rotate(-90 12 12)"
          style={{ transition: 'stroke-dashoffset 1s linear' }} />
      </svg>
      <span>{remaining}</span>
      <style>{ringCss}</style>
    </span>
  );
}

const ringCss = `
  .cm-ring { position: relative; flex-shrink: 0; color: var(--cm-acc-ink); display: inline-block; }
  .cm-ring.low { color: var(--cm-warn-text); }
  .cm-ring svg { display: block; }
  .cm-ring span { position: absolute; inset: 0; display: flex; align-items: center; justify-content: center; font: 600 8.5px var(--cm-mono); }
`;

function CodeCard({
  code, now, selected, masked, showNext, pasted, onSelect, onPaste, onHotpNext,
}: {
  code: CodeDto; now?: CodeNow; selected: boolean; masked: boolean; showNext: boolean;
  pasted: PastedState | null; onSelect: () => void; onPaste: () => void; onHotpNext: () => void;
}) {
  const totpLike = code.kind !== 'hotp';
  const remaining = now?.remaining ?? code.period;
  const low = totpLike && remaining <= 5;
  const isPasted = pasted?.id === code.id;
  return (
    <div
      role="button"
      tabIndex={-1}
      className={`code-card ${selected ? 'selected' : ''} ${isPasted ? 'pasted' : ''} ${masked ? 'masked' : ''}`}
      onClick={onSelect}
      onDoubleClick={onPaste}
    >
      {code.pinned && <span className="pin-stripe" />}
      <div className="head">
        <Monogram name={code.issuer} color={issuerColor(code.issuer)} size={30} />
        <div className="who">
          <div className="iss">{code.issuer}{code.kind !== 'totp' && <Badge type="2fa" label={code.kind} />}</div>
          <div className="acct">{code.account}</div>
        </div>
        {code.pinned && <Pin size={13} strokeWidth={2} className="pin" />}
      </div>
      <div className="body">
        <div className={`digits ${low ? 'low' : ''} ${code.kind === 'steam' ? 'steam' : ''}`}>{now ? groupCode(now.code) : '··· ···'}</div>
        {masked && <div className="reveal"><Eye size={14} strokeWidth={1.8} />Focus to reveal</div>}
        {low && showNext && now?.next && <div className="next">next <span>{groupCode(now.next)}</span></div>}
      </div>
      {isPasted ? (
        <div className="foot done">
          <Check size={14} strokeWidth={2.4} />
          <span className="msg">
            {pasted.app ? <>Pasted into {sourceName(pasted.app)}</> : <>Copied</>}
            <span> · not saved to history</span>
          </span>
        </div>
      ) : code.kind === 'hotp' ? (
        <div className="foot">
          <span className="meta">counter #{code.counter}</span>
          <span className="grow" />
          <Btn sm kind="ghost" icon={RefreshCw} kbd="N" onClick={(e) => { e.stopPropagation(); onHotpNext(); }}>Next</Btn>
        </div>
      ) : (
        <div className="foot">
          <Ring remaining={remaining} period={code.period} />
          <span className={`meta ${low ? 'low' : ''}`}>{remaining}s</span>
          <span className="grow" />
          {code.tags.slice(0, 2).map((t) => <span key={t} className="tag">{t}</span>)}
        </div>
      )}
    </div>
  );
}

export function CodesView({
  codes, now, selectedId, masked, sharing, showNext, pasted, clockNow,
  onSelect, onPaste, onHotpNext, onImport, onAdd, onManage,
}: {
  codes: CodeDto[];
  now: Record<number, CodeNow>;
  selectedId: number | null;
  masked: boolean;
  sharing: boolean;
  showNext: boolean;
  pasted: PastedState | null;
  clockNow: number;
  onSelect: (id: number) => void;
  onPaste: (id: number) => void;
  onHotpNext: (id: number) => void;
  onImport: () => void;
  onAdd: () => void;
  onManage: () => void;
}) {
  const ref = useRef<HTMLDivElement>(null);
  useEffect(() => {
    ref.current?.querySelector('.code-card.selected')?.scrollIntoView({ block: 'nearest', inline: 'nearest' });
  }, [selectedId]);

  if (codes.length === 0) {
    return (
      <EmptyState icon={Shield} title="No two-factor codes yet" hint="Import from Ente Auth or paste an otpauth:// link. Codes stay on this computer and never enter your clip history.">
        <Btn kind="primary" icon={Upload} kbd="I" onClick={onImport}>Import from Ente Auth</Btn>
        <Btn icon={Plus} kbd="N" onClick={onAdd}>Add manually</Btn>
        <style>{css}</style>
      </EmptyState>
    );
  }
  const clearsIn = pasted?.clearsAt ? Math.max(0, Math.ceil((pasted.clearsAt - Math.max(clockNow, Date.now())) / 1000)) : null;
  return (
    <div className="codes">
      <div className="codes-row" ref={ref} onWheel={wheelToHorizontal}>
        {codes.map((c) => (
          <CodeCard
            key={c.id}
            code={c}
            now={now[c.id]}
            selected={c.id === selectedId}
            // The focused card always shows its digits; the rest blur while masked.
            masked={masked && c.id !== selectedId}
            showNext={showNext}
            pasted={pasted}
            onSelect={() => onSelect(c.id)}
            onPaste={() => onPaste(c.id)}
            onHotpNext={() => onHotpNext(c.id)}
          />
        ))}
      </div>
      <div className="codes-note">
        <ShieldCheck size={13} strokeWidth={1.8} className="ok" />
        Codes are generated on this computer — never saved to clip history, never synced to your phone.
        {clearsIn != null && clearsIn > 0 && <span>· Clipboard clears in <b>{clearsIn}s</b></span>}
        <span className="grow" />
        {sharing ? (
          <span className="share"><EyeOff size={13} strokeWidth={1.8} />Masked — screen sharing detected</span>
        ) : masked ? (
          <span className="share"><EyeOff size={13} strokeWidth={1.8} />Masked</span>
        ) : null}
        <button type="button" className="link" onClick={onManage}>Manage</button>
        <button type="button" className="link" onClick={onImport}>Import</button>
      </div>
      <style>{css}</style>
    </div>
  );
}

const css = `
  .codes { height: 100%; display: flex; flex-direction: column; }
  .codes-row { flex: 1; min-height: 0; display: flex; gap: 12px; padding: 14px 18px 8px; box-sizing: border-box; overflow-x: auto; overflow-y: hidden; }
  .codes-row::-webkit-scrollbar { height: 6px; }
  .codes-row::-webkit-scrollbar-thumb { background: color-mix(in srgb, var(--cm-border-strong) 70%, transparent); border-radius: 3px; }
  .codes-note { height: 26px; flex-shrink: 0; display: flex; align-items: center; gap: 8px; padding: 0 20px;
    font-size: 11.5px; font-weight: 500; color: var(--cm-text-secondary); white-space: nowrap; }
  .codes-note .ok { color: var(--cm-ok); }
  .codes-note b { color: var(--cm-text); font-weight: 500; font-family: var(--cm-mono); }
  .codes-note .grow { flex: 1; }
  .codes-note .share { display: inline-flex; align-items: center; gap: 6px; color: var(--cm-acc-ink); }
  .codes-note .link { background: none; border: none; padding: 0 0 0 10px; cursor: pointer; font: 500 11.5px var(--cm-font); color: var(--cm-text-secondary); }
  .codes-note .link:hover { color: var(--cm-acc-ink); }

  .code-card { position: relative; width: 250px; height: 100%; flex-shrink: 0; box-sizing: border-box; border-radius: 14px; padding: 12px;
    display: flex; flex-direction: column; gap: 10px; overflow: hidden; cursor: pointer; outline: none;
    background: var(--cm-surface); border: 1px solid var(--cm-border-subtle);
    transition: background var(--cm-transition), border-color var(--cm-transition), box-shadow var(--cm-transition); }
  .code-card:hover { background: var(--cm-surface-raised); border-color: var(--cm-border-strong); }
  .code-card.selected { background: var(--cm-surface-raised); border-color: var(--cm-acc-ink); box-shadow: 0 0 0 3px color-mix(in srgb, var(--cm-accent) 20%, transparent); }
  .code-card.pasted { border-color: var(--cm-ok); box-shadow: 0 0 0 3px color-mix(in srgb, var(--cm-ok) 15%, transparent); }
  .code-card .pin-stripe { position: absolute; top: 0; left: 0; right: 0; height: 3px; background: var(--cm-accent); }
  .code-card .head { display: flex; align-items: center; gap: 10px; }
  .code-card .who { flex: 1; min-width: 0; }
  .code-card .iss { display: flex; align-items: center; gap: 6px; font-size: 13px; font-weight: 600; color: var(--cm-text); }
  .code-card .acct { font-size: 11.5px; color: var(--cm-text-secondary); margin-top: 1px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .code-card .pin { color: var(--cm-acc-ink); flex-shrink: 0; }
  .code-card .body { flex: 1; display: flex; flex-direction: column; justify-content: center; position: relative; }
  .code-card .digits { font: 600 32px var(--cm-mono); letter-spacing: 2px; color: var(--cm-text); user-select: none; transition: filter var(--cm-transition); }
  .code-card .digits.steam { letter-spacing: 5px; }
  .code-card .digits.low { color: var(--cm-warn-text); }
  .code-card.masked:not(:hover) .digits { filter: blur(9px); }
  .code-card .reveal { position: absolute; inset: 0; display: none; align-items: center; gap: 6px; font-size: 12px; font-weight: 500; color: var(--cm-text-secondary); }
  .code-card.masked:not(:hover) .reveal { display: flex; }
  .code-card.masked:not(:hover) .next { visibility: hidden; }
  .code-card .next { font: 500 12px var(--cm-mono); color: var(--cm-text-secondary); margin-top: 2px; }
  .code-card .next span { color: var(--cm-text); }
  .code-card .foot { display: flex; align-items: center; gap: 6px; min-height: 28px; }
  .code-card .foot.done { gap: 7px; font-size: 12px; font-weight: 500; line-height: 1.3; color: var(--cm-ok); }
  .code-card .foot.done svg { flex-shrink: 0; }
  .code-card .foot.done .msg { color: var(--cm-ok); }
  .code-card .foot.done .msg span { color: var(--cm-text-secondary); }
  .code-card .foot .grow { flex: 1; }
  .code-card .meta { font: 500 11px var(--cm-mono); color: var(--cm-text-secondary); }
  .code-card .meta.low { color: var(--cm-warn-text); }
  .code-card .tag { height: 18px; padding: 0 6px; border-radius: 5px; border: 1px solid var(--cm-border-strong); font-size: 10.5px; font-weight: 500; color: var(--cm-text-secondary); display: inline-flex; align-items: center; }

`;
