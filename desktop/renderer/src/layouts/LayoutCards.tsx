import { useEffect, useRef } from 'react';
import { ClipCard } from '../components/ClipCard';
import { wheelToHorizontal, type LayoutProps } from './types';

export function LayoutCards({ clips, selectedHash, density, onSelect, buildActions, canSend, multiSelected }: LayoutProps) {
  const ref = useRef<HTMLDivElement>(null);
  const multiMode = (multiSelected?.size ?? 0) > 0;

  // Keep the keyboard selection in view.
  useEffect(() => {
    ref.current?.querySelector('.card.selected')?.scrollIntoView({ block: 'nearest', inline: 'nearest' });
  }, [selectedHash]);

  return (
    <div className="cards-row" ref={ref} onWheel={wheelToHorizontal}>
      {clips.map((c) => (
        <ClipCard
          key={c.id}
          clip={c}
          density={density}
          state={c.hash === selectedHash ? 'selected' : 'default'}
          onSelect={(mod) => onSelect(c.hash, mod)}
          actions={buildActions?.(c)}
          canSend={canSend?.(c) ?? false}
          multiSelected={multiSelected?.has(c.hash) ?? false}
          multiMode={multiMode}
        />
      ))}
      <style>{`
        .cards-row {
          display: flex; gap: 12px; padding: 14px 18px; box-sizing: border-box;
          overflow-x: auto; overflow-y: hidden; height: 100%;
        }
        .cards-row::-webkit-scrollbar { height: 6px; }
        .cards-row::-webkit-scrollbar-thumb { background: color-mix(in srgb, var(--cm-border-strong) 70%, transparent); border-radius: 3px; }
      `}</style>
    </div>
  );
}
