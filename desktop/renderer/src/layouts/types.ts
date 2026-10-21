import type { ClipDto } from '../../../electron/ipc-types';
import type { ClipCardActions, Density } from '../components/ClipCard';

/** Props every panel layout receives from PanelLayout. */
export interface LayoutProps {
  clips: ClipDto[];
  selectedHash: string | null;
  density: Density;
  onSelect: (hash: string, mod?: { ctrlKey: boolean; metaKey: boolean; shiftKey?: boolean }) => void;
  buildActions?: (clip: ClipDto) => ClipCardActions;
  canSend?: (clip: ClipDto) => boolean;
  multiSelected?: Set<string>;
  /** Paste the given clip (Spotlight's primary button). */
  onPaste?: (clip: ClipDto) => void;
  /** Open a link clip in the browser. */
  onOpen?: (clip: ClipDto) => void;
  searchActive?: boolean;
}

/** Maps vertical wheel to horizontal scroll on horizontal strips (~1.5 cards per tick). */
export function wheelToHorizontal(e: React.WheelEvent<HTMLElement>) {
  if (e.deltaX === 0 && e.deltaY !== 0) {
    e.currentTarget.scrollLeft += e.deltaY * 2;
  }
}
