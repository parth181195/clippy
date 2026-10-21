import { useState, type CSSProperties, type MouseEvent } from 'react';
import { Check, ExternalLink, Pencil, Pin, Send, Smartphone, Star, Terminal, Trash2, type LucideIcon } from 'lucide-react';
import * as Menu from '@radix-ui/react-context-menu';
import type { ClipActionDto, ClipDto } from '../../../electron/ipc-types';
import { SourceIcon } from './SourceIcon';
import { Badge } from './Badge';
import { ClipPreview } from './ClipPreview';
import { guessLanguage, relTime, sourceName } from '../lib/clipMeta';

export { relTime };

export type CardState = 'default' | 'selected';
export type Density = 'compact' | 'comfortable' | 'spacious';

/** Card width per density; height always fills the row. */
const WIDTH: Record<Density, number> = { compact: 184, comfortable: 216, spacious: 248 };

export interface SyncTarget {
  deviceId: string;
  name: string;
  isConnected: boolean;
}

export interface ClipCardActions {
  onSend?: () => void;
  onSendToDevice?: (deviceId: string) => void;
  /** Paired-device list. When > 1, the context menu shows a "Send to…" submenu. */
  sendTargets?: SyncTarget[];
  onToggleFavorite?: () => void;
  onTogglePin?: () => void;
  onDelete?: () => void;
  onEdit?: () => void;
  onRunAction?: (actionId: number) => void;
}

const EDITABLE = ['text', 'link', 'code', 'color', 'emoji'];

export function ClipCard({
  clip,
  state = 'default',
  density = 'comfortable',
  width,
  compact,
  onSelect = () => {},
  actions,
  canSend = false,
  multiSelected = false,
  multiMode = false,
}: {
  clip: ClipDto;
  state?: CardState;
  density?: Density;
  /** Overrides the density width (Spotlight strip, Mosaic grid cells). */
  width?: number | string;
  compact?: boolean;
  onSelect?: (mod: { ctrlKey: boolean; metaKey: boolean; shiftKey?: boolean }) => void;
  actions?: ClipCardActions;
  canSend?: boolean;
  multiSelected?: boolean;
  /** Any card is multi-selected → every card shows a check circle. */
  multiMode?: boolean;
}) {
  const ct = clip.contentType;
  const [clipActions, setClipActions] = useState<ClipActionDto[]>([]);
  const tight = compact || density === 'compact';
  const style: CSSProperties = { width: width ?? WIDTH[density] };
  const app = sourceName(clip.sourceApp);

  const card = (
    <div
      role="button"
      tabIndex={-1}
      className={`card type-${ct}${state === 'selected' ? ' selected' : ''}${multiSelected ? ' multi' : ''}${tight ? ' tight' : ''}`}
      style={style}
      onClick={(e) => onSelect({ ctrlKey: e.ctrlKey, metaKey: e.metaKey, shiftKey: e.shiftKey })}
    >
      {clip.isPinned && <span className="pin-stripe" />}
      <div className="top">
        <Badge type={ct} label={ct === 'code' ? guessLanguage(clip.preview) : undefined} />
        <span className="src">
          <SourceIcon sourceApp={clip.sourceApp} />
          {app && <span className="src-name">{app}</span>}
        </span>
        {multiMode && <span className={`check ${multiSelected ? 'on' : ''}`}>{multiSelected && <Check size={11} strokeWidth={3} />}</span>}
      </div>
      <div className="content"><ClipPreview clip={clip} /></div>
      <div className="bottom">
        <span className="time">{relTime(clip.createdAt)}</span>
        {clip.isPinned && <span className="pinned"><Pin size={11} strokeWidth={2} />Pinned</span>}
        <span className="grow" />
        <span className={`star ${clip.isFavorite ? 'on' : ''}`}>
          <Star size={13} strokeWidth={1.8} fill={clip.isFavorite ? 'currentColor' : 'none'} />
        </span>
      </div>
      {actions && (
        <QuickBar
          items={[
            [Smartphone, 'Send to phone', 'Ctrl S', actions.onSend, canSend],
            [Star, clip.isFavorite ? 'Unfavorite' : 'Favorite', 'F', actions.onToggleFavorite, true],
            [Pin, clip.isPinned ? 'Unpin' : 'Pin', 'P', actions.onTogglePin, true],
            [Pencil, 'Edit', 'E', actions.onEdit, EDITABLE.includes(ct)],
            [Trash2, 'Delete', 'Del', actions.onDelete, true],
          ]}
        />
      )}
      <style>{cardCss}</style>
    </div>
  );

  if (!actions) return card;

  const onMenuOpen = (open: boolean) => {
    if (open && actions.onRunAction) {
      window.clippy.actionsList(ct).then(setClipActions).catch(() => setClipActions([]));
    }
  };
  const sendTargets = actions.sendTargets;

  return (
    <Menu.Root onOpenChange={onMenuOpen}>
      <Menu.Trigger asChild>{card}</Menu.Trigger>
      <Menu.Portal>
        <Menu.Content className="cm-ctx" collisionPadding={8}>
          {actions.onRunAction && clipActions.length > 0 && (
            <>
              {clipActions.map((a) => (
                <Menu.Item key={a.id} className="cm-ctx-item" onSelect={() => actions.onRunAction!(a.id)}>
                  {a.kind === 'open_url' ? <ExternalLink size={13} strokeWidth={1.8} /> : <Terminal size={13} strokeWidth={1.8} />}
                  <span>{a.label}</span>
                </Menu.Item>
              ))}
              <Menu.Separator className="cm-ctx-sep" />
            </>
          )}
          {actions.onSend && (!sendTargets || sendTargets.length <= 1) && (
            <Menu.Item className="cm-ctx-item" disabled={!canSend} onSelect={actions.onSend}>
              <Send size={13} strokeWidth={1.8} />
              <span>Send to phone</span>
              <span className="cm-ctx-kbd">Ctrl S</span>
            </Menu.Item>
          )}
          {actions.onSendToDevice && sendTargets && sendTargets.length > 1 && (
            <Menu.Sub>
              <Menu.SubTrigger className="cm-ctx-item">
                <Send size={13} strokeWidth={1.8} />
                <span>Send to…</span>
              </Menu.SubTrigger>
              <Menu.Portal>
                <Menu.SubContent className="cm-ctx" sideOffset={4}>
                  {sendTargets.map((t) => (
                    <Menu.Item key={t.deviceId} className="cm-ctx-item" onSelect={() => actions.onSendToDevice!(t.deviceId)}>
                      <span className={`cm-ctx-dot ${t.isConnected ? 'on' : ''}`} />
                      <span>{t.name}</span>
                      {!t.isConnected && <span className="cm-ctx-kbd">queue</span>}
                    </Menu.Item>
                  ))}
                </Menu.SubContent>
              </Menu.Portal>
            </Menu.Sub>
          )}
          {actions.onEdit && EDITABLE.includes(ct) && (
            <Menu.Item className="cm-ctx-item" onSelect={actions.onEdit}>
              <Pencil size={13} strokeWidth={1.8} />
              <span>Edit</span>
              <span className="cm-ctx-kbd">E</span>
            </Menu.Item>
          )}
          <Menu.Separator className="cm-ctx-sep" />
          {actions.onToggleFavorite && (
            <Menu.Item className="cm-ctx-item" onSelect={actions.onToggleFavorite}>
              <Star size={13} strokeWidth={1.8} fill={clip.isFavorite ? 'currentColor' : 'none'} />
              <span>{clip.isFavorite ? 'Unfavorite' : 'Favorite'}</span>
              <span className="cm-ctx-kbd">F</span>
            </Menu.Item>
          )}
          {actions.onTogglePin && (
            <Menu.Item className="cm-ctx-item" onSelect={actions.onTogglePin}>
              <Pin size={13} strokeWidth={1.8} fill={clip.isPinned ? 'currentColor' : 'none'} />
              <span>{clip.isPinned ? 'Unpin' : 'Pin'}</span>
              <span className="cm-ctx-kbd">P</span>
            </Menu.Item>
          )}
          {actions.onDelete && (
            <>
              <Menu.Separator className="cm-ctx-sep" />
              <Menu.Item className="cm-ctx-item danger" onSelect={actions.onDelete}>
                <Trash2 size={13} strokeWidth={1.8} />
                <span>Delete</span>
                <span className="cm-ctx-kbd">Del</span>
              </Menu.Item>
            </>
          )}
        </Menu.Content>
      </Menu.Portal>
      <style>{ctxMenuCss}</style>
    </Menu.Root>
  );
}

type QuickItem = [LucideIcon, string, string, (() => void) | undefined, boolean];

/** Hover quick-action bar along the card's bottom edge; each button shows its name + key. */
function QuickBar({ items }: { items: QuickItem[] }) {
  return (
    <div className="quickbar" onClick={(e: MouseEvent) => e.stopPropagation()}>
      {items.map(([Icon, label, key, run, enabled]) => (
        <button key={key} type="button" className="qb" disabled={!enabled || !run} onClick={() => run?.()} aria-label={label}>
          <Icon size={15} strokeWidth={1.6} />
          <span className="tip">{label}<span>{key}</span></span>
        </button>
      ))}
    </div>
  );
}

const ctxMenuCss = `
  .cm-ctx {
    min-width: 210px; padding: 4px;
    background: var(--cm-surface-raised);
    border: 1px solid var(--cm-border-strong);
    border-radius: 10px; box-shadow: var(--cm-overlay-shadow);
    z-index: 9999; font-family: var(--cm-font);
  }
  :root[data-theme='light'] .cm-ctx { background: #fff; }
  .cm-ctx-item {
    display: flex; align-items: center; gap: 10px;
    padding: 7px 10px; border-radius: 6px; cursor: pointer;
    font-size: 12.5px; color: var(--cm-text); outline: none;
  }
  .cm-ctx-item span:nth-of-type(1) { flex: 1; }
  .cm-ctx-item .cm-ctx-kbd { font-family: var(--cm-mono); font-size: 10.5px; color: var(--cm-text-tertiary); }
  .cm-ctx-item[data-highlighted] { background: var(--cm-accent); color: var(--cm-on-acc); }
  .cm-ctx-item[data-highlighted] .cm-ctx-kbd { color: inherit; opacity: .7; }
  .cm-ctx-item[data-disabled] { color: var(--cm-text-tertiary); cursor: not-allowed; }
  .cm-ctx-item.danger { color: var(--cm-warn-text); }
  .cm-ctx-item.danger[data-highlighted] { background: var(--cm-warn); color: #fff; }
  .cm-ctx-sep { height: 1px; background: var(--cm-border-subtle); margin: 4px 2px; }
  .cm-ctx-dot { width: 6px; height: 6px; border-radius: 3px; margin-right: 2px; background: var(--cm-text-tertiary); flex: none !important; }
  .cm-ctx-dot.on { background: var(--cm-ok); }
`;

const cardCss = `
  .card {
    position: relative; height: 100%; flex-shrink: 0; box-sizing: border-box;
    display: flex; flex-direction: column; gap: 10px; padding: 12px;
    background: var(--cm-surface);
    border: 1px solid var(--cm-border-subtle);
    border-radius: var(--cm-radius-card);
    color: var(--cm-text); text-align: left; font-family: var(--cm-font);
    overflow: hidden; cursor: pointer; outline: none;
    transition: transform var(--cm-transition), background var(--cm-transition), border-color var(--cm-transition), box-shadow var(--cm-transition);
  }
  .card.tight { padding: 10px; gap: 8px; }
  .card:hover { background: var(--cm-surface-raised); border-color: var(--cm-border-strong); transform: translateY(-2px); box-shadow: 0 12px 28px rgba(0,0,0,.3); }
  .card.selected, .card.multi { background: var(--cm-surface-raised); border-color: var(--cm-acc-ink); }
  .card.selected { box-shadow: 0 0 0 3px color-mix(in srgb, var(--cm-accent) 20%, transparent); }
  .card.selected:hover { border-color: var(--cm-acc-ink); box-shadow: 0 0 0 3px color-mix(in srgb, var(--cm-accent) 20%, transparent), 0 12px 28px rgba(0,0,0,.3); }
  .pin-stripe { position: absolute; top: 0; left: 0; right: 0; height: 3px; background: var(--cm-accent); }
  .card .top { display: flex; align-items: center; gap: 7px; min-height: 20px; }
  .card .src { display: flex; align-items: center; gap: 5px; min-width: 0; flex: 1; }
  .card .src-icon { display: inline-flex; flex-shrink: 0; }
  .card .src-name { font-size: 11px; font-weight: 500; color: var(--cm-text-secondary); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .card .check { width: 18px; height: 18px; border-radius: 9px; flex-shrink: 0; box-sizing: border-box;
    border: 1.5px solid var(--cm-border-strong); display: flex; align-items: center; justify-content: center; color: var(--cm-on-acc); }
  .card .check.on { background: var(--cm-accent); border-color: var(--cm-accent); }
  .card .content { flex: 1; min-height: 0; overflow: hidden; }
  .card .bottom { display: flex; align-items: center; gap: 6px; min-height: 16px; transition: opacity var(--cm-transition); }
  .card .grow { flex: 1; }
  .card .time { font: 500 10.5px var(--cm-mono); color: var(--cm-text-secondary); }
  .card .pinned { display: inline-flex; align-items: center; gap: 3px; font-size: 10px; font-weight: 600; color: var(--cm-acc-ink); letter-spacing: .3px; text-transform: uppercase; }
  .card .star { display: inline-flex; color: var(--cm-text-tertiary); }
  .card .star.on { color: var(--cm-acc-ink); }

  .card .quickbar {
    position: absolute; left: 8px; right: 8px; bottom: 8px; height: 36px;
    display: flex; align-items: center; justify-content: space-between; padding: 0 4px;
    border-radius: 10px; border: 1px solid var(--cm-border-strong);
    background: rgba(14,14,20,.92); backdrop-filter: blur(10px);
    opacity: 0; transform: translateY(4px); pointer-events: none;
    transition: opacity var(--cm-transition), transform var(--cm-transition);
  }
  :root[data-theme='light'] .card .quickbar { background: rgba(255,255,255,.96); }
  .card:hover .quickbar { opacity: 1; transform: none; pointer-events: auto; }
  .card:hover .bottom { opacity: 0; }
  .card .qb { position: relative; width: 32px; height: 28px; border-radius: 7px; border: none; background: transparent;
    color: var(--cm-text); display: flex; align-items: center; justify-content: center; cursor: pointer; }
  .card .qb:hover:not(:disabled) { background: var(--cm-accent); color: var(--cm-on-acc); }
  .card .qb:disabled { color: var(--cm-text-tertiary); cursor: default; }
  .card .qb .tip { position: absolute; bottom: 36px; left: -4px; display: none; align-items: center; gap: 6px; padding: 5px 8px; border-radius: 7px;
    background: var(--cm-text); color: var(--cm-bg); font-size: 11px; font-weight: 500; white-space: nowrap; pointer-events: none; z-index: 3; }
  .card .qb .tip span { font: 500 10px var(--cm-mono); opacity: .65; }
  .card .qb:nth-child(n+4) .tip { left: auto; right: -4px; }
  .card .qb:hover .tip { display: inline-flex; }
`;
