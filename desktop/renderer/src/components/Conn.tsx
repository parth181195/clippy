import { Smartphone, WifiOff } from 'lucide-react';
import { Spin } from './Mark';

export type ConnChipState = 'synced' | 'offline' | 'unpaired' | 'connecting' | 'paused';

/** Footer connection chip. `ago` is a pre-formatted relative time ("2s ago"). */
export function Conn({
  state,
  device,
  ago,
  onPair,
}: {
  state: ConnChipState;
  device?: string | null;
  ago?: string | null;
  onPair?: () => void;
}) {
  const name = device || 'phone';
  return (
    <span className={`cm-conn cm-conn-${state}`}>
      {state === 'synced' && <><span className="dot" />synced with <b>{name}</b>{ago && <> · {ago}</>}</>}
      {state === 'offline' && <><WifiOff size={12} strokeWidth={1.8} />{name} offline{ago && <> · last seen {ago}</>}</>}
      {state === 'connecting' && <><Spin size={11} />Connecting to {name}…</>}
      {state === 'paused' && <><span className="dot warn" />Capture paused · sync off</>}
      {state === 'unpaired' && (
        <>
          <Smartphone size={12} strokeWidth={1.8} />No device paired ·{' '}
          <button type="button" className="pair" onClick={onPair}>Pair phone →</button>
        </>
      )}
      <style>{css}</style>
    </span>
  );
}

/** "2s ago" / "4m ago" / "3h ago" / "2d ago". */
export function ago(ts: number | null | undefined, now = Date.now()): string | null {
  if (!ts) return null;
  const s = Math.max(0, Math.round((now - ts) / 1000));
  if (s < 60) return `${s}s ago`;
  if (s < 3600) return `${Math.floor(s / 60)}m ago`;
  if (s < 86400) return `${Math.floor(s / 3600)}h ago`;
  return `${Math.floor(s / 86400)}d ago`;
}

const css = `
  .cm-conn {
    display: inline-flex; align-items: center; gap: 7px; flex-shrink: 0;
    height: 22px; padding: 0 9px; border-radius: 11px; box-sizing: border-box;
    border: 1px solid var(--cm-border-subtle);
    font-family: var(--cm-font); font-size: 11.5px; font-weight: 500;
    color: var(--cm-text-secondary); white-space: nowrap;
  }
  .cm-conn b { color: var(--cm-text); font-weight: 500; }
  .cm-conn .dot { width: 6px; height: 6px; border-radius: 3px; flex-shrink: 0; background: var(--cm-ok);
    box-shadow: 0 0 0 3px color-mix(in srgb, var(--cm-ok) 15%, transparent); }
  .cm-conn .dot.warn { background: var(--cm-warn); box-shadow: none; }
  .cm-conn-synced {
    background: color-mix(in srgb, var(--cm-ok) 7%, transparent);
    border-color: color-mix(in srgb, var(--cm-ok) 20%, transparent);
  }
  .cm-conn .pair {
    background: none; border: none; padding: 0; cursor: pointer;
    font: inherit; color: var(--cm-acc-ink);
  }
  .cm-conn .pair:hover { text-decoration: underline; }
`;
