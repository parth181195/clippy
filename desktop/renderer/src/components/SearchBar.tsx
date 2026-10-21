import { forwardRef, useImperativeHandle, useRef, useState } from 'react';
import { Search, X } from 'lucide-react';
import { Kbd } from './Kbd';

export interface SearchBarHandle {
  focus: () => void;
}

export const SearchBar = forwardRef<
  SearchBarHandle,
  {
    value: string;
    onChange: (v: string) => void;
    placeholder?: string;
  }
>(({ value, onChange, placeholder = 'Search clipboard…' }, ref) => {
  const inputRef = useRef<HTMLInputElement>(null);
  const [focused, setFocused] = useState(false);
  useImperativeHandle(ref, () => ({ focus: () => inputRef.current?.focus() }));
  return (
    <div className={`search ${focused ? 'focused' : ''}`}>
      <span className="icon"><Search size={14} strokeWidth={1.8} /></span>
      <input
        ref={inputRef}
        type="text"
        value={value}
        placeholder={placeholder}
        onChange={(e) => onChange(e.target.value)}
        onFocus={() => setFocused(true)}
        onBlur={() => setFocused(false)}
      />
      {!value && !focused && <Kbd>/</Kbd>}
      {value && (
        <button className="clear" onClick={() => onChange('')} type="button" aria-label="Clear">
          <X size={13} strokeWidth={2} />
        </button>
      )}
      <style>{searchCss}</style>
    </div>
  );
});

const searchCss = `
  .search {
    display: flex; align-items: center; gap: 8px; flex-shrink: 0;
    height: 34px; padding: 0 11px; width: 340px; box-sizing: border-box;
    background: var(--cm-surface-sunken);
    border-radius: 9px;
    border: 1px solid var(--cm-border-subtle);
    transition: border-color var(--cm-transition), box-shadow var(--cm-transition);
  }
  :root[data-theme='light'] .search { background: #fff; }
  .search.focused {
    border-color: var(--cm-acc-ink);
    box-shadow: 0 0 0 3px color-mix(in srgb, var(--cm-accent) 16%, transparent);
  }
  .search input {
    flex: 1; min-width: 0; background: transparent; border: none; outline: none;
    color: var(--cm-text); font-family: var(--cm-font); font-size: 13px;
  }
  .search input::placeholder { color: var(--cm-text-tertiary); }
  .search .icon { color: var(--cm-text-secondary); display: inline-flex; }
  .search .clear { background: transparent; border: none; cursor: pointer; color: var(--cm-text-secondary); padding: 2px; display: inline-flex; align-items: center; }
  .search .clear:hover { color: var(--cm-text); }
`;
