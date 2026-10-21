import { useEffect } from 'react';
import { Ban, Image, Info, Keyboard, Shield, SlidersHorizontal, Smartphone, Zap, type LucideIcon } from 'lucide-react';
import { useSettingsStore } from '../lib/store';
import { General } from './settings/General';
import { Hotkeys } from './settings/Hotkeys';
import { Exclusions } from './settings/Exclusions';
import { Appearance } from './settings/Appearance';
import { Devices } from './settings/Devices';
import { Actions } from './settings/Actions';
import { CodesSettings } from './settings/CodesSettings';
import { About } from './settings/About';

export type SettingsSection = 'General' | 'Hotkeys' | 'Exclusions' | 'Layout' | 'Devices' | 'Actions' | 'Two-factor codes' | 'About';

export const SETTINGS_NAV: Array<[SettingsSection, LucideIcon]> = [
  ['General', SlidersHorizontal], ['Hotkeys', Keyboard], ['Exclusions', Ban], ['Layout', Image],
  ['Devices', Smartphone], ['Actions', Zap], ['Two-factor codes', Shield], ['About', Info],
];

/** Settings for a wide, short strip: icon nav on the left, tiled controls beside their labels. */
export function SettingsView({
  section, onSection, onPair, onImportCodes, onAddCode, onManageCodes, onToast,
}: {
  section: SettingsSection;
  onSection: (s: SettingsSection) => void;
  onPair: () => void;
  onImportCodes: () => void;
  onAddCode: () => void;
  onManageCodes: () => void;
  onToast: (msg: string) => void;
}) {
  const s = useSettingsStore((st) => st.s);
  const save = useSettingsStore((st) => st.save);

  // ↑/↓ move between sections when focus isn't in a form control.
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      const t = e.target as HTMLElement | null;
      if (t && (t.tagName === 'INPUT' || t.tagName === 'SELECT' || t.tagName === 'TEXTAREA')) return;
      if (e.key !== 'ArrowDown' && e.key !== 'ArrowUp') return;
      e.preventDefault();
      const i = SETTINGS_NAV.findIndex(([n]) => n === section);
      onSection(SETTINGS_NAV[(i + (e.key === 'ArrowDown' ? 1 : -1) + SETTINGS_NAV.length) % SETTINGS_NAV.length][0]);
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [section, onSection]);

  if (!s) return null;
  return (
    <div className="settings">
      <nav>
        {SETTINGS_NAV.map(([name, Icon]) => (
          <button key={name} type="button" className={name === section ? 'on' : ''} onClick={() => onSection(name)}>
            <Icon size={14} strokeWidth={1.6} />{name}
          </button>
        ))}
      </nav>
      <div className="settings-body">
        {section === 'General' && <General s={s} save={save} onCleared={(n) => onToast(`Cleared ${n.toLocaleString()} clip${n === 1 ? '' : 's'}`)} />}
        {section === 'Hotkeys' && <Hotkeys s={s} save={save} />}
        {section === 'Exclusions' && <Exclusions s={s} save={save} />}
        {section === 'Layout' && <Appearance s={s} save={save} />}
        {section === 'Devices' && <Devices onPair={onPair} />}
        {section === 'Actions' && <Actions />}
        {section === 'Two-factor codes' && <CodesSettings s={s} save={save} onImport={onImportCodes} onAdd={onAddCode} onManage={onManageCodes} />}
        {section === 'About' && <About s={s} save={save} />}
      </div>
      <style>{css}</style>
    </div>
  );
}

const css = `
  .settings { height: 100%; display: flex; }
  .settings nav { width: 210px; flex-shrink: 0; padding: 12px 10px; box-sizing: border-box; border-right: 1px solid var(--cm-border-subtle);
    display: flex; flex-direction: column; gap: 1px; overflow-y: auto; }
  .settings nav button { display: flex; align-items: center; gap: 9px; height: 28px; flex-shrink: 0; padding: 0 10px; border-radius: 7px; border: none;
    background: transparent; cursor: pointer; text-align: left; font: 500 12.5px var(--cm-font); color: var(--cm-text-secondary); }
  .settings nav button:hover { color: var(--cm-text); }
  .settings nav button.on { background: var(--cm-surface-raised); color: var(--cm-text); box-shadow: inset 2px 0 0 var(--cm-acc-ink); }
  .settings nav button.on svg { color: var(--cm-acc-ink); }
  .settings nav button:focus-visible { outline: none; box-shadow: var(--cm-ring); }
  .settings-body { flex: 1; min-width: 0; padding: 14px 20px; box-sizing: border-box; overflow-y: auto; }
`;
