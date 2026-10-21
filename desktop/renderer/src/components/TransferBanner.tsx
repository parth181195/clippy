import { useRef } from 'react';
import { AlertTriangle, Check, Download, File, Image } from 'lucide-react';
import type { TransferProgressEvent } from '../../../electron/ipc-types';
import { Toast } from './Toast';
import { Btn } from './Btn';
import { fmtBytes } from '../lib/clipMeta';

/** Live transfer toasts (bottom-right): progress, speed and ETA, Cancel while running. */
export function TransferBanner({ transfers, device }: { transfers: TransferProgressEvent[]; device: string | null }) {
  // First-seen time per transfer → average throughput since it started.
  const started = useRef(new Map<string, { at: number; bytes: number }>());
  if (transfers.length === 0) return null;
  const now = Date.now();
  return (
    <div className="tr-stack">
      {transfers.map((t) => {
        if (!started.current.has(t.transferId)) started.current.set(t.transferId, { at: now, bytes: t.sent });
        const s0 = started.current.get(t.transferId)!;
        const secs = Math.max(0.001, (now - s0.at) / 1000);
        const rate = (t.sent - s0.bytes) / secs;
        const eta = rate > 0 ? Math.ceil((t.total - t.sent) / rate) : null;
        const peer = device ?? 'phone';
        if (t.failed) {
          return <Toast key={t.transferId} icon={AlertTriangle} tone="warn" width={380} title={`${t.direction === 'out' ? 'Couldn’t send' : 'Couldn’t receive'} ${t.name}`} sub={t.failed} />;
        }
        if (t.done) {
          return (
            <Toast key={t.transferId} icon={Check} tone="ok" width={380}
              title={t.direction === 'out' ? `Sent to ${peer}` : `Received from ${peer}`}
              sub={`${t.name} · ${fmtBytes(t.total)}`} />
          );
        }
        return (
          <Toast
            key={t.transferId}
            icon={t.direction === 'in' ? Download : t.kind === 'image' ? Image : File}
            title={t.direction === 'out' ? `Sending ${t.name} to ${peer}` : `Receiving ${t.name} from ${peer}`}
            sub={`${fmtBytes(t.sent)} / ${fmtBytes(t.total)}${rate > 0 ? ` · ${fmtBytes(rate)}/s` : ''}${eta != null ? ` · ${eta}s left` : ''}`}
            progress={t.total ? t.sent / t.total : 0}
            action={<Btn sm kind="ghost" kbd="Esc" onClick={() => void window.clippy.cancelTransfer(t.transferId)}>Cancel</Btn>}
          />
        );
      })}
      <style>{`.tr-stack { position: absolute; right: 20px; bottom: 50px; z-index: 45; display: flex; flex-direction: column; gap: 8px; align-items: flex-end; }`}</style>
    </div>
  );
}
