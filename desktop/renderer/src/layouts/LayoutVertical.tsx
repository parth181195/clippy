import { useEffect, useRef } from 'react';
import { ClipCard } from '../components/ClipCard';
import type { LayoutProps } from './types';

/** Left/right docked panel: one column of full-width compact cards. */
export function LayoutVertical({ clips, selectedHash, onSelect, buildActions, canSend, multiSelected }: LayoutProps) {
  const ref = useRef<HTMLDivElement>(null);
  const multiMode = (multiSelected?.size ?? 0) > 0;
  useEffect(() => {
    ref.current?.querySelector('.card.selected')?.scrollIntoView({ block: 'nearest' });
  }, [selectedHash]);

  return (
    <div className="vlist" ref={ref}>
      {clips.map((c) => (
        <div key={c.id} className="vcell" style={{ height: c.contentType === 'image' ? 200 : c.contentType === 'emoji' || c.contentType === 'color' ? 112 : 136 }}>
          <ClipCard
            clip={c}
            width="100%"
            compact
            state={c.hash === selectedHash ? 'selected' : 'default'}
            onSelect={(mod) => onSelect(c.hash, mod)}
            actions={buildActions?.(c)}
            canSend={canSend?.(c) ?? false}
            multiSelected={multiSelected?.has(c.hash) ?? false}
            multiMode={multiMode}
          />
        </div>
      ))}
      <style>{`
        .vlist { height: 100%; overflow-y: auto; padding: 10px 12px; box-sizing: border-box; display: flex; flex-direction: column; gap: 10px; }
        .vlist .vcell { flex-shrink: 0; }
      `}</style>
    </div>
  );
}
