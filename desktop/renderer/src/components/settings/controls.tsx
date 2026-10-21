import { forwardRef, type InputHTMLAttributes, type ReactNode } from 'react';
import type { LucideIcon } from 'lucide-react';

/** Native <select> in v0.4 clothing (keeps keyboard + a11y behaviour for free). */
export function Select<T extends string | number>({
  value, options, onChange, width, disabled,
}: {
  value: T;
  options: Array<[T, string]>;
  onChange: (v: T) => void;
  width?: number;
  disabled?: boolean;
}) {
  return (
    <span className="cm-select" style={{ width }}>
      <select
        value={String(value)}
        disabled={disabled}
        onChange={(e) => {
          const raw = e.target.value;
          const hit = options.find(([v]) => String(v) === raw);
          if (hit) onChange(hit[0]);
        }}
      >
        {options.map(([v, label]) => <option key={String(v)} value={String(v)}>{label}</option>)}
      </select>
      <style>{css}</style>
    </span>
  );
}

/** Segmented control. */
export function Seg<T extends string>({ value, options, onChange }: { value: T; options: Array<[T, string]>; onChange: (v: T) => void }) {
  return (
    <span className="cm-seg" role="radiogroup">
      {options.map(([v, label]) => (
        <button key={v} type="button" role="radio" aria-checked={v === value} className={v === value ? 'on' : ''} onClick={() => onChange(v)}>
          {label}
        </button>
      ))}
      <style>{css}</style>
    </span>
  );
}

/** Text input with optional leading icon and trailing slot. */
export const TextInput = forwardRef<HTMLInputElement, InputHTMLAttributes<HTMLInputElement> & {
  icon?: LucideIcon; mono?: boolean; error?: boolean; right?: ReactNode; h?: number; w?: number;
}>(({ icon: Icon, mono, error, right, h = 34, w, className = '', ...rest }, ref) => (
  <label className={`cm-input ${error ? 'error' : ''} ${className}`} style={{ height: h, width: w, flex: w ? 'none' : 1 }}>
    {Icon && <Icon size={14} strokeWidth={1.8} />}
    <input ref={ref} className={mono ? 'mono' : ''} spellCheck={false} {...rest} />
    {right}
    <style>{css}</style>
  </label>
));

const css = `
  .cm-select { position: relative; display: inline-flex; flex-shrink: 0; }
  .cm-select select {
    appearance: none; width: 100%; height: 30px; padding: 0 28px 0 10px; box-sizing: border-box; cursor: pointer;
    border-radius: 8px; background: var(--cm-surface-raised); border: 1px solid var(--cm-border-strong);
    font: 500 12.5px var(--cm-font); color: var(--cm-text); outline: none;
    background-image: linear-gradient(45deg, transparent 50%, var(--cm-text-secondary) 50%), linear-gradient(135deg, var(--cm-text-secondary) 50%, transparent 50%);
    background-position: calc(100% - 14px) 50%, calc(100% - 10px) 50%; background-size: 4px 4px; background-repeat: no-repeat;
  }
  .cm-select select:focus-visible { box-shadow: var(--cm-ring); }
  .cm-select select:disabled { opacity: .45; cursor: default; }
  .cm-seg { display: inline-flex; padding: 2px; border-radius: 9px; background: var(--cm-surface-sunken); border: 1px solid var(--cm-border-subtle); flex-shrink: 0; }
  .cm-seg button { height: 26px; padding: 0 11px; border-radius: 7px; border: none; background: transparent; cursor: pointer;
    font: 500 12px var(--cm-font); color: var(--cm-text-secondary); white-space: nowrap; }
  .cm-seg button:hover { color: var(--cm-text); }
  .cm-seg button.on { background: var(--cm-surface-raised); color: var(--cm-text); box-shadow: 0 0 0 1px var(--cm-border-strong); }
  .cm-seg button:focus-visible { outline: none; box-shadow: var(--cm-ring); }
  .cm-input { display: flex; align-items: center; gap: 8px; min-width: 0; padding: 0 11px; box-sizing: border-box; border-radius: 9px;
    background: var(--cm-surface-sunken); border: 1px solid var(--cm-border-subtle); color: var(--cm-text-secondary); }
  :root[data-theme='light'] .cm-input { background: #fff; }
  .cm-input:focus-within { border-color: var(--cm-acc-ink); box-shadow: 0 0 0 3px color-mix(in srgb, var(--cm-accent) 16%, transparent); }
  .cm-input.error { border-color: var(--cm-warn); }
  .cm-input input { flex: 1; min-width: 0; background: transparent; border: none; outline: none; color: var(--cm-text); font: 400 13px var(--cm-font); }
  .cm-input input.mono { font-family: var(--cm-mono); }
  .cm-input input::placeholder { color: var(--cm-text-tertiary); }
`;
