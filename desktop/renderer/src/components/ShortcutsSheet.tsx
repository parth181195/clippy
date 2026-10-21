import { useEffect } from 'react';
import { Keys } from './Kbd';
import type { Settings } from '../../../electron/ipc-types';
import { chordKeys } from './settings/HotkeyField';

type Row = [string[], string];

/** "?" overlay: every shortcut, grouped. Global chords come from Settings. */
export function ShortcutsSheet({ s, onClose }: { s: Settings; onClose: () => void }) {
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape' || e.key === '?') { e.preventDefault(); e.stopPropagation(); onClose(); }
    };
    window.addEventListener('keydown', onKey, true);
    return () => window.removeEventListener('keydown', onKey, true);
  }, [onClose]);

  const global: Row[] = [
    [chordKeys(s.hotkeyPanel), 'Open / close Clippy'],
    [chordKeys(s.hotkeyPasteLast), 'Paste the last clip'],
    [chordKeys(s.hotkeyIncognito), 'Toggle incognito'],
    ...(s.hotkeyPickColor ? [[chordKeys(s.hotkeyPickColor), 'Pick a color'] as Row] : []),
    ...(s.hotkeyCodes ? [[chordKeys(s.hotkeyCodes), 'Open 2FA codes'] as Row] : []),
  ];
  const groups: Array<[string, Row[]]> = [
    ['Clips', [[['↵'], 'Paste'], [['⇧', '↵'], 'Paste into a terminal'], [['←', '→'], 'Move'], [['/'], 'Search'], [['Tab'], 'Next type filter'],
      [['F'], 'Favorite'], [['P'], 'Pin'], [['E'], 'Edit'], [['O'], 'Open link'], [['Ctrl', 'S'], 'Send to phone'], [['Del'], 'Delete']]],
    ['Select', [[['Ctrl', 'Click'], 'Add / remove'], [['⇧', 'Click'], 'Add a range'], [['↵'], 'Paste all'], [['M'], 'Merge into one clip'], [['Esc'], 'Clear selection']]],
    ['Codes', [[['↵'], 'Paste code'], [['Ctrl', 'C'], 'Copy code'], [['P'], 'Pin'], [['M'], 'Mask / unmask'], [['N'], 'Next HOTP code']]],
    ['Panel', [[['Ctrl', ','], 'Settings'], [['Ctrl', 'P'], 'Pair a phone'], [['Ctrl', '⇧', 'I'], 'Incognito'], [['?'], 'This sheet'], [['Esc'], 'Back / hide']]],
    ['Global', global],
  ];
  return (
    <div className="sheet" role="dialog" aria-label="Keyboard shortcuts" onClick={onClose}>
      <div className="sheet-in" onClick={(e) => e.stopPropagation()}>
        {groups.map(([title, rows]) => (
          <div key={title} className="grp">
            <div className="t">{title}</div>
            {rows.map(([k, label]) => <div key={label} className="r"><span>{label}</span><Keys k={k} /></div>)}
          </div>
        ))}
      </div>
      <style>{`
        .sheet { position: absolute; inset: 0; z-index: 60; background: color-mix(in srgb, var(--cm-bg) 82%, transparent); backdrop-filter: blur(6px);
          display: flex; align-items: center; justify-content: center; animation: cm-toast-in 150ms cubic-bezier(.2,.9,.3,1); }
        .sheet-in { display: grid; grid-template-columns: repeat(5, minmax(0, 220px)); gap: 26px; padding: 18px 24px; border-radius: 14px; max-height: calc(100% - 24px); overflow: auto;
          background: var(--cm-surface); border: 1px solid var(--cm-border-strong); box-shadow: var(--cm-overlay-shadow); }
        .panel.vertical .sheet-in { grid-template-columns: minmax(0, 1fr); }
        .sheet .t { font: 600 10.5px var(--cm-mono); letter-spacing: 1px; text-transform: uppercase; color: var(--cm-text-secondary); margin-bottom: 8px; }
        .sheet .r { display: flex; align-items: center; justify-content: space-between; gap: 10px; height: 24px; font-size: 12px; color: var(--cm-text); }
      `}</style>
    </div>
  );
}
