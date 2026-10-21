import { useEffect, useRef } from 'react';
import type { ContentType } from '../../../electron/ipc-types';
import { ClipCard } from '../components/ClipCard';
import { wheelToHorizontal, type LayoutProps } from './types';

/** Grid span per type — [columns, rows] in a 2-row, 118 px-column grid. */
const SPAN: Record<ContentType, [number, number]> = {
  image: [2, 2], code: [2, 1], link: [2, 1], text: [2, 1], color: [1, 1], emoji: [1, 1], file: [1, 2],
};

export function LayoutMosaic({ clips, selectedHash, onSelect, buildActions, canSend, multiSelected }: LayoutProps) {
  const ref = useRef<HTMLDivElement>(null);
  const multiMode = (multiSelected?.size ?? 0) > 0;
  useEffect(() => {
    ref.current?.querySelector('.card.selected')?.scrollIntoView({ block: 'nearest', inline: 'nearest' });
  }, [selectedHash]);

  return (
    <div className="mosaic" ref={ref} onWheel={wheelToHorizontal}>
      {clips.map((c) => {
        const [cs, rs] = SPAN[c.contentType] ?? [1, 1];
        return (
          <div key={c.id} className={`cell r${rs}`} style={{ gridColumn: `span ${cs}`, gridRow: `span ${rs}` }}>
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
        );
      })}
      <style>{`
        .mosaic {
          height: 100%; display: grid; grid-template-rows: repeat(2, minmax(0, 1fr));
          grid-auto-columns: 118px; grid-auto-flow: column dense; gap: 10px;
          padding: 12px 18px; box-sizing: border-box; overflow-x: auto; overflow-y: hidden;
        }
        .mosaic .cell { min-width: 0; min-height: 0; }
        /* One-row cells are short: keep the preview to what fits. */
        .mosaic .cell.r1 .pv-link .url { display: none; }
        .mosaic .cell.r1 .pv-link .title { -webkit-line-clamp: 1; }
        .mosaic .cell.r1 .pv-text { -webkit-line-clamp: 3; }
        .mosaic::-webkit-scrollbar { height: 6px; }
        .mosaic::-webkit-scrollbar-thumb { background: color-mix(in srgb, var(--cm-border-strong) 70%, transparent); border-radius: 3px; }
      `}</style>
    </div>
  );
}
