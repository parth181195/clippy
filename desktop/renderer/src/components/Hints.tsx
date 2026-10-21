import { Keys } from './Kbd';

/** A key chord and what it does, e.g. [['Ctrl', 'S'], 'Send']. */
export type Hint = [string[], string];

/** Footer key-hint strip — legible keycaps, one label per chord. */
export function Hints({ items }: { items: Hint[] }) {
  return (
    <span className="cm-hints">
      {items.map(([k, label]) => (
        <span key={label} className="cm-hint"><Keys k={k} />{label}</span>
      ))}
      <style>{css}</style>
    </span>
  );
}

const css = `
  .cm-hints { display: flex; align-items: center; gap: 14px; min-width: 0; overflow: hidden; }
  .cm-hint {
    display: inline-flex; align-items: center; gap: 6px; flex-shrink: 0;
    font-family: var(--cm-font); font-size: 12px; font-weight: 500;
    color: var(--cm-text-secondary); white-space: nowrap;
  }
`;
