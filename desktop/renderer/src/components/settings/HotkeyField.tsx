import { useEffect, useState } from 'react';
import { Keys } from '../Kbd';
import { Btn } from '../Btn';

const KEY_NAMES: Record<string, string> = {
  ' ': 'Space', ArrowUp: 'Up', ArrowDown: 'Down', ArrowLeft: 'Left', ArrowRight: 'Right',
  Escape: 'Esc', Enter: 'Enter', Backspace: 'Backspace', Delete: 'Delete', Tab: 'Tab',
  ',': ',', '.': '.', '/': '/', ';': ';', "'": "'", '[': '[', ']': ']', '-': '-', '=': '=', '`': '`',
};

/** KeyboardEvent → Electron accelerator ("Ctrl+Alt+Shift+V"); null while only modifiers are down. */
export function chordFromEvent(e: KeyboardEvent): string | null {
  if (['Control', 'Shift', 'Alt', 'Meta', 'Super', 'OS'].includes(e.key)) return null;
  // e.code gives the physical key so Shift doesn't turn "1" into "!".
  let key = KEY_NAMES[e.key] ?? '';
  if (!key) {
    if (/^Key[A-Z]$/.test(e.code)) key = e.code.slice(3);
    else if (/^Digit\d$/.test(e.code)) key = e.code.slice(5);
    else if (/^F\d{1,2}$/.test(e.key)) key = e.key;
    else key = e.key.length === 1 ? e.key.toUpperCase() : e.key;
  }
  const mods = [e.ctrlKey && 'Ctrl', e.altKey && 'Alt', e.shiftKey && 'Shift', e.metaKey && 'Super'].filter(Boolean) as string[];
  if (mods.length === 0 && !/^F\d{1,2}$/.test(key)) return null; // bare keys would hijack typing
  return [...mods, key].join('+');
}

/** "Ctrl+Alt+Shift+V" → keycaps (⇧ for Shift, like the design). */
export const chordKeys = (accel: string) => accel.split('+').map((k) => (k === 'Shift' ? '⇧' : k));

/** Keycaps + Rebind; while listening, the next chord becomes the binding (Esc cancels). */
export function HotkeyField({ value, onChange, onListening }: { value: string | null; onChange: (accel: string) => void; onListening?: (on: boolean) => void }) {
  const [listening, setListening] = useState(false);
  const [partial, setPartial] = useState('');

  useEffect(() => {
    onListening?.(listening);
    if (!listening) return;
    const down = (e: KeyboardEvent) => {
      e.preventDefault();
      e.stopPropagation();
      if (e.key === 'Escape' && !e.ctrlKey && !e.altKey && !e.shiftKey) { setListening(false); setPartial(''); return; }
      const chord = chordFromEvent(e);
      if (chord) { setListening(false); setPartial(''); onChange(chord); }
      else setPartial([e.ctrlKey && 'Ctrl', e.altKey && 'Alt', e.shiftKey && '⇧', e.metaKey && 'Super'].filter(Boolean).join(' '));
    };
    window.addEventListener('keydown', down, true);
    return () => window.removeEventListener('keydown', down, true);
  }, [listening]); // eslint-disable-line react-hooks/exhaustive-deps

  return (
    <span className="hk">
      {listening ? (
        <span className="hk-listen"><span className="dot" />{partial ? `${partial} …` : 'Press keys…'}</span>
      ) : value ? (
        <Keys k={chordKeys(value)} size="lg" />
      ) : (
        <span className="hk-none">Not set</span>
      )}
      <Btn sm kind={listening ? 'secondary' : 'ghost'} onClick={() => setListening(!listening)}>{listening ? 'Cancel' : value ? 'Rebind' : 'Set'}</Btn>
      <style>{css}</style>
    </span>
  );
}

const css = `
  .hk { display: flex; align-items: center; gap: 10px; flex-shrink: 0; }
  .hk-listen { display: inline-flex; align-items: center; gap: 6px; font: 500 12px var(--cm-mono); color: var(--cm-acc-ink); }
  .hk-listen .dot { width: 6px; height: 6px; border-radius: 3px; background: var(--cm-accent); animation: cm-pulse 1.2s infinite; }
  .hk-none { font: 500 12px var(--cm-mono); color: var(--cm-text-tertiary); }
`;
