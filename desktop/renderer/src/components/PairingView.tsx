import { useEffect, useRef, useState } from 'react';
import { AlertTriangle, Check, Pencil, RefreshCw } from 'lucide-react';
import type { ConnStatus, PairingResult } from '../../../electron/ipc-types';
import { Btn } from './Btn';
import { Spin } from './Mark';
import { Conn } from './Conn';

type Phase = 'starting' | 'waiting' | 'expired' | 'connected' | 'error';

/** Pair a phone: QR + typed-code fallback, live expiry, connected / expired states. */
export function PairingView({ onClose, onRename }: { onClose: () => void; onRename?: () => void }) {
  const [res, setRes] = useState<PairingResult | null>(null);
  const [phase, setPhase] = useState<Phase>('starting');
  const [error, setError] = useState<string | null>(null);
  const [phone, setPhone] = useState<string | null>(null);
  const [now, setNow] = useState(Date.now());
  const done = useRef(false);

  async function start() {
    setPhase('starting');
    setError(null);
    try {
      // '' → main uses this computer's hostname as the name the phone shows.
      const r = await window.clippy.pairingBegin('');
      setRes(r);
      setPhase('waiting');
    } catch (e) {
      setError(String(e));
      setPhase('error');
    }
  }

  useEffect(() => {
    void start();
    const off = window.clippy.onConnState((s: ConnStatus) => {
      if (s.state === 'connected') { done.current = true; setPhone(s.deviceName); setPhase('connected'); }
    });
    // Leaving before a phone connected abandons the pairing.
    return () => { off(); if (!done.current) void window.clippy.pairingCancel().catch(() => {}); };
  }, []);

  useEffect(() => {
    if (phase !== 'waiting') return;
    const t = window.setInterval(() => setNow(Date.now()), 500);
    return () => window.clearInterval(t);
  }, [phase]);
  useEffect(() => {
    if (phase === 'waiting' && res && now >= res.expiresAt) setPhase('expired');
  }, [now, phase, res]);

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if ((e.key === 'r' || e.key === 'R') && (phase === 'expired' || phase === 'waiting' || phase === 'error')) { e.preventDefault(); void start(); }
      else if (e.key === 'Enter' && phase === 'connected') { e.preventDefault(); onClose(); }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  });

  const left = res ? Math.max(0, Math.ceil((res.expiresAt - now) / 1000)) : 0;
  const steps = ['Open Clippy on your Android phone', 'Tap “Pair with desktop”', 'Point the camera at this code'];
  const expired = phase === 'expired';
  return (
    <div className="pair">
      <div className={`qr ${phase === 'connected' ? 'ok' : ''}`}>
        {phase === 'connected' ? (
          <div className="paired"><span className="tick"><Check size={34} strokeWidth={2.6} /></span>Paired</div>
        ) : res ? (
          <div className={`img ${expired ? 'dim' : ''}`} dangerouslySetInnerHTML={{ __html: res.qrSvg }} />
        ) : <Spin size={22} />}
        {expired && (
          <div className="expired-over">
            <span>Code expired</span>
            <Btn sm kind="primary" icon={RefreshCw} kbd="R" onClick={() => void start()}>New code</Btn>
          </div>
        )}
      </div>
      <div className="info">
        <div className={`eyebrow ${expired || phase === 'error' ? 'bad' : phase === 'connected' ? 'good' : ''}`}>
          {phase === 'connected' ? 'CONNECTED' : expired || phase === 'error' ? 'PAIRING FAILED' : 'PAIR A PHONE'}
        </div>
        <div className="title">
          {phase === 'connected' ? `Paired with ${phone ?? 'your phone'}` : expired ? 'That code timed out' : phase === 'error' ? 'Couldn’t start pairing' : 'Scan with your phone'}
        </div>
        {phase === 'connected' ? (
          <div className="col">
            <Conn state="synced" device={phone} ago="just now" />
            <span className="txt">Text clips sync automatically over your LAN, end-to-end encrypted. Send files and images with Ctrl S.</span>
            <div className="row">
              <Btn kind="primary" sm kbd="↵" onClick={onClose}>Done</Btn>
              {onRename && <Btn sm icon={Pencil} onClick={onRename}>Rename device</Btn>}
            </div>
          </div>
        ) : expired ? (
          <div className="txt">Pairing codes last a minute. Make sure both devices are on the same Wi-Fi network and that your firewall allows mDNS (UDP 5353).</div>
        ) : phase === 'error' ? (
          <div className="txt err"><AlertTriangle size={14} strokeWidth={1.8} />{error}</div>
        ) : (
          <div className="steps">{steps.map((s, i) => <div key={s} className="step"><span className="n">{i + 1}</span>{s}</div>)}</div>
        )}
      </div>
      {phase !== 'connected' && res && (
        <div className="codebox">
          <div className="lbl">Or type this code on your phone</div>
          <div className={`code ${expired ? 'old' : ''}`}>{res.shortCode}</div>
          <div className="st">
            {expired ? <><AlertTriangle size={13} strokeWidth={1.8} />Expired</> : <><Spin />Waiting for phone · expires {Math.floor(left / 60)}:{String(left % 60).padStart(2, '0')}</>}
          </div>
        </div>
      )}
      <style>{css}</style>
    </div>
  );
}

const css = `
  .pair { height: 100%; display: flex; align-items: center; gap: 40px; padding: 0 40px; box-sizing: border-box; }
  .pair .qr { width: 208px; height: 208px; border-radius: 16px; background: #fff; flex-shrink: 0; position: relative;
    display: flex; align-items: center; justify-content: center; }
  .pair .qr.ok { box-shadow: 0 0 0 3px var(--cm-ok); }
  .pair .qr .img { width: 176px; height: 176px; }
  .pair .qr .img svg { width: 100%; height: 100%; display: block; }
  .pair .qr .img.dim { opacity: .18; }
  .pair .paired { display: flex; flex-direction: column; align-items: center; gap: 10px; color: #16161F; font-size: 13px; font-weight: 600; }
  .pair .tick { width: 64px; height: 64px; border-radius: 32px; background: var(--cm-ok); color: #0B3B26; display: flex; align-items: center; justify-content: center; }
  .pair .expired-over { position: absolute; display: flex; flex-direction: column; align-items: center; gap: 8px; font-size: 13px; font-weight: 600; color: #16161F; }
  .pair .info { flex: 1; min-width: 0; max-width: 620px; }
  .pair .eyebrow { font: 600 10.5px var(--cm-mono); letter-spacing: 1.2px; color: var(--cm-acc-ink); margin-bottom: 8px; }
  .pair .eyebrow.bad { color: var(--cm-warn-text); }
  .pair .eyebrow.good { color: var(--cm-ok); }
  .pair .title { font-size: 24px; font-weight: 600; letter-spacing: -.5px; }
  .pair .col { margin-top: 12px; display: flex; flex-direction: column; gap: 10px; align-items: flex-start; }
  .pair .row { display: flex; gap: 8px; }
  .pair .txt { margin-top: 10px; font-size: 13px; line-height: 1.55; color: var(--cm-text-secondary); }
  .pair .col .txt { margin-top: 0; }
  .pair .txt.err { display: flex; gap: 6px; align-items: center; color: var(--cm-warn-text); }
  .pair .steps { margin-top: 14px; display: flex; flex-direction: column; gap: 8px; }
  .pair .step { display: flex; align-items: center; gap: 10px; font-size: 13.5px; color: var(--cm-text); }
  .pair .step .n { width: 20px; height: 20px; border-radius: 10px; border: 1px solid var(--cm-border-strong); display: flex; align-items: center; justify-content: center;
    font: 600 11px var(--cm-mono); color: var(--cm-text-secondary); }
  .pair .codebox { width: 340px; flex-shrink: 0; padding: 18px; box-sizing: border-box; border-radius: 14px; background: var(--cm-surface); border: 1px solid var(--cm-border-subtle); }
  .pair .codebox .lbl { font-size: 12px; font-weight: 500; color: var(--cm-text-secondary); }
  .pair .codebox .code { margin-top: 8px; font: 600 15px/1.5 var(--cm-mono); letter-spacing: 1px; color: var(--cm-text); word-break: break-all; user-select: all; }
  .pair .codebox .code.old { color: var(--cm-text-tertiary); text-decoration: line-through; }
  .pair .codebox .st { display: flex; align-items: center; gap: 8px; margin-top: 10px; font: 500 11.5px var(--cm-mono); color: var(--cm-text-secondary); }
`;
