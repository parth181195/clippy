import type { ReactNode } from 'react';

export function Kbd({ children, size = 'md' }: { children: ReactNode; size?: 'md' | 'lg' }) {
  return (
    <>
      <span className={`cm-kbd cm-kbd-${size}`}>{children}</span>
      <style>{css}</style>
    </>
  );
}

/** A chord rendered as adjacent keycaps: <Keys k={['Ctrl', 'S']} />. */
export function Keys({ k, size = 'md' }: { k: string[]; size?: 'md' | 'lg' }) {
  return (
    <span className="cm-keys">
      {k.map((x, i) => <Kbd key={i} size={size}>{x}</Kbd>)}
    </span>
  );
}

const css = `
  .cm-kbd {
    display: inline-flex; align-items: center; justify-content: center;
    box-sizing: border-box; white-space: nowrap;
    padding: 0 5px; border-radius: 5px;
    background: var(--cm-surface-raised);
    border: 1px solid var(--cm-border-strong); border-bottom-width: 2px;
    color: var(--cm-text);
    font-family: var(--cm-mono); font-weight: 500; line-height: 1;
  }
  .cm-kbd-md { min-width: 20px; height: 20px; font-size: 11px; }
  .cm-kbd-lg { min-width: 24px; height: 24px; font-size: 12px; }
  .cm-keys { display: inline-flex; gap: 3px; flex-shrink: 0; }
`;
