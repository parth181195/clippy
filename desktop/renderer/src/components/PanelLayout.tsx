import type { ReactNode } from 'react';
import { Code2, Copy, File, Image, Link, Palette, Search, Smile, Smartphone, Star, Type, type LucideIcon } from 'lucide-react';
import { LayoutCards } from '../layouts/LayoutCards';
import { LayoutSpotlight } from '../layouts/LayoutSpotlight';
import { LayoutSectioned } from '../layouts/LayoutSectioned';
import { LayoutMosaic } from '../layouts/LayoutMosaic';
import { EmptyState } from './EmptyState';
import { Btn } from './Btn';
import type { ClipDto } from '../../../electron/ipc-types';
import type { ClipCardActions, Density } from './ClipCard';

export function PanelLayout({
  layout,
  clips,
  selectedHash,
  density,
  filter,
  onSelect,
  focusOverride = null,
  buildActions,
  canSend,
  multiSelected,
  hotkeyPanel,
  onClearSearch,
  onPair,
  paired,
}: {
  layout: 'cards' | 'spotlight' | 'sectioned' | 'mosaic';
  clips: ClipDto[];
  selectedHash: string | null;
  density: Density;
  filter: { search: string; type: string | null; favoritesOnly: boolean };
  onSelect: (hash: string, mod?: { ctrlKey: boolean; metaKey: boolean }) => void;
  focusOverride?: ReactNode | null;
  buildActions?: (clip: ClipDto) => ClipCardActions;
  canSend?: (clip: ClipDto) => boolean;
  multiSelected?: Set<string>;
  hotkeyPanel?: string;
  onClearSearch?: () => void;
  onPair?: () => void;
  paired?: boolean;
}) {
  if (clips.length === 0) {
    if (filter.search) {
      return (
        <EmptyState icon={Search} title={`No matches for “${filter.search}”`} hint="Try fewer words, or a different filter.">
          <Btn kbd="Esc" onClick={onClearSearch}>Clear search</Btn>
        </EmptyState>
      );
    }
    if (filter.favoritesOnly) {
      return <EmptyState icon={Star} title="No favorites yet" hint="Press Ctrl S on a clip to favorite it — favorites are never pruned from history." />;
    }
    if (filter.type) {
      const [Icon, title, hint] = FILTER_EMPTY[filter.type] ?? [Copy, 'Nothing here yet', 'Copy something of this type and it shows up here.'];
      return <EmptyState icon={Icon} title={title} hint={hint} />;
    }
    return (
      <EmptyState
        icon={Copy}
        title="Your clipboard history starts here"
        hint={`Copy anything — text, links, images, files — and it shows up here.${hotkeyPanel ? ` Summon Clippy any time with ${hotkeyPanel.replace(/\+/g, ' ')}.` : ''}`}
      >
        {!paired && <Btn kind="primary" icon={Smartphone} onClick={onPair}>Pair your phone</Btn>}
      </EmptyState>
    );
  }
  switch (layout) {
    case 'cards':     return <LayoutCards   clips={clips} selectedHash={selectedHash} density={density} onSelect={onSelect} buildActions={buildActions} canSend={canSend} multiSelected={multiSelected} />;
    case 'spotlight': return <LayoutSpotlight clips={clips} selectedHash={selectedHash} onSelect={onSelect} focusOverride={focusOverride} />;
    case 'sectioned': return <LayoutSectioned clips={clips} selectedHash={selectedHash} onSelect={onSelect} searchActive={!!filter.search} />;
    case 'mosaic':    return <LayoutMosaic    clips={clips} selectedHash={selectedHash} onSelect={onSelect} filterActive={!!filter.type} />;
  }
}

const FILTER_EMPTY: Record<string, [LucideIcon, string, string]> = {
  text: [Type, 'No text clips yet', 'Copy any text and it shows up here.'],
  image: [Image, 'No images yet', 'Copy an image or take a screenshot to the clipboard.'],
  link: [Link, 'No links yet', 'Copy a URL from your browser or anywhere else.'],
  code: [Code2, 'No code yet', 'Copies from your editor or terminal are detected as code.'],
  color: [Palette, 'No colors yet', 'Copy a hex/rgb/hsl value, or pick one from the screen.'],
  emoji: [Smile, 'No emoji yet', 'Copy an emoji and it shows up here.'],
  file: [File, 'No files yet', 'Copy a file in your file manager. Files up to 100 MB can be sent to your phone.'],
};
