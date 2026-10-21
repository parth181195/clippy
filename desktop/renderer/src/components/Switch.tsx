import * as RSwitch from '@radix-ui/react-switch';

export function Switch({
  checked,
  onCheckedChange,
}: {
  checked: boolean;
  onCheckedChange: (next: boolean) => void;
}) {
  return (
    <>
      <RSwitch.Root
        checked={checked}
        onCheckedChange={onCheckedChange}
        className="cm-switch"
      >
        <RSwitch.Thumb className="cm-switch-thumb" />
      </RSwitch.Root>
      <style>{css}</style>
    </>
  );
}

const css = `
  .cm-switch {
    width: 34px; height: 20px; padding: 0; flex-shrink: 0;
    background: var(--cm-surface-raised);
    border: 1px solid var(--cm-border-strong);
    border-radius: 10px; position: relative; cursor: pointer; box-sizing: border-box;
    transition: background var(--cm-transition), border-color var(--cm-transition);
  }
  .cm-switch:focus-visible { outline: none; box-shadow: var(--cm-ring); }
  .cm-switch[data-state="checked"] {
    background: var(--cm-accent); border-color: var(--cm-accent);
  }
  .cm-switch-thumb {
    position: absolute; top: 2px; left: 2px;
    display: block; width: 14px; height: 14px; border-radius: 7px;
    background: var(--cm-text-secondary);
    transition: transform var(--cm-transition), background var(--cm-transition);
    will-change: transform;
  }
  .cm-switch[data-state="checked"] .cm-switch-thumb {
    transform: translateX(14px); background: var(--cm-on-acc);
  }
`;
