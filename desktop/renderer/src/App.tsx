import { useEffect, useRef, useState } from 'react';
import { ArrowLeft, Check, EyeOff, Pipette, Plus, Settings as SettingsIcon, Shield, Star, Upload } from 'lucide-react';
import { PanelLayout } from './components/PanelLayout';
import { Kbd } from './components/Kbd';
import { Mark } from './components/Mark';
import { IconBtn } from './components/IconBtn';
import { Hints, type Hint } from './components/Hints';
import { Conn, ago, type ConnChipState } from './components/Conn';
import { Btn } from './components/Btn';
import { Toast } from './components/Toast';
import { CodesView, type PastedState } from './components/codes/CodesView';
import { ImportFlow } from './components/codes/ImportFlow';
import { ManageCodes } from './components/codes/ManageCodes';
import { AddCode } from './components/codes/AddCode';
import { ColorDetail } from './components/ColorDetail';
import { SearchBar, type SearchBarHandle } from './components/SearchBar';
import { FilterChip } from './components/FilterChip';
import { SettingsView, type SettingsSection } from './components/SettingsView';
import { EditPane } from './components/EditPane';
import { PairingView } from './components/PairingView';
import type { ClipDto, ConnStatus, IncognitoState, TransferProgressEvent } from '../../electron/ipc-types';
import { TransferBanner } from './components/TransferBanner';
import {
  useClipsStore,
  useCodesStore,
  useFilterStore,
  useSelectionStore,
  useSettingsStore,
} from './lib/store';
import './clippy.d';

type Mode = 'list' | 'settings' | 'edit' | 'pair' | 'color' | 'import' | 'codes-manage' | 'codes-add';

const TYPES = ['text', 'image', 'link', 'code', 'color', 'emoji', 'file'] as const;

export function App() {
  const clips = useClipsStore((s) => s.clips);
  const refresh = useClipsStore((s) => s.refresh);
  const toggleFavorite = useClipsStore((s) => s.toggleFavorite);
  const togglePin = useClipsStore((s) => s.togglePin);
  const deleteClip = useClipsStore((s) => s.delete);
  const counts = useClipsStore((s) => s.counts);

  const settings = useSettingsStore((s) => s.s);
  const loadSettings = useSettingsStore((s) => s.load);

  const filter = useFilterStore();
  const selectedHash = useSelectionStore((s) => s.hash);
  const setByHash = useSelectionStore((s) => s.setByHash);

  const [mode, setMode] = useState<Mode>('list');
  const [editingId, setEditingId] = useState<number | null>(null);
  const [conn, setConn] = useState<ConnStatus>({ state: 'unpaired', deviceName: null });
  const [toast, setToast] = useState<{ msg: string; tone?: 'ok' | 'warn' } | null>(null);
  const [transfers, setTransfers] = useState<TransferProgressEvent[]>([]);
  const [multiSel, setMultiSel] = useState<Set<string>>(new Set());
  const [syncDevices, setSyncDevices] = useState<{ deviceId: string; name: string; isConnected: boolean; lastSeen: number }[]>([]);
  const [incog, setIncog] = useState<IncognitoState>({ on: false, endsAt: null });
  // Two-factor codes: the Codes chip swaps the clip list for the codes row.
  const codes = useCodesStore((s) => s.codes);
  const codesNow = useCodesStore((s) => s.now);
  const sharing = useCodesStore((s) => s.sharing);
  const [codesView, setCodesView] = useState(false);
  const [codeSel, setCodeSel] = useState<number | null>(null);
  const [maskToggle, setMaskToggle] = useState<boolean | null>(null); // M: per-session override
  const [pasted, setPasted] = useState<PastedState | null>(null);
  const [settingsSection, setSettingsSection] = useState<SettingsSection>('General');
  /** 2FA sub-views (import/manage/add) opened from Settings return there on Esc. */
  const [codesFromSettings, setCodesFromSettings] = useState(false);
  const [now, setNow] = useState(() => Date.now());
  const searchRef = useRef<SearchBarHandle>(null);
  const openCodesRef = useRef<() => void>(() => {});

  // 1 s clock for the incognito countdown and "synced · 2s ago" — only ticks
  // while something on screen depends on it.
  useEffect(() => {
    if (!incog.on && !codesView && conn.state !== 'connected' && conn.state !== 'disconnected') return;
    const t = window.setInterval(() => setNow(Date.now()), 1000);
    return () => window.clearInterval(t);
  }, [incog.on, codesView, conn.state]);

  // Codes: list on boot + on change; current codes every second while visible.
  useEffect(() => {
    const st = useCodesStore.getState();
    void st.load();
    void window.clippy.screenSharing().then(st.setSharing).catch(() => {});
    const offCodes = window.clippy.onCodesChanged(() => { void useCodesStore.getState().load(); void useCodesStore.getState().tick(); });
    const offShare = window.clippy.onScreenSharing((on) => useCodesStore.getState().setSharing(on));
    const offOpen = window.clippy.onOpenCodes(() => openCodesRef.current());
    return () => { offCodes(); offShare(); offOpen(); };
  }, []);
  useEffect(() => {
    if (!codesView || mode !== 'list') return;
    void useCodesStore.getState().tick();
    const t = window.setInterval(() => { if (document.visibilityState === 'visible') void useCodesStore.getState().tick(); }, 1000);
    return () => window.clearInterval(t);
  }, [codesView, mode]);

  // Refresh last-sync time while connected (main doesn't push activity events).
  useEffect(() => {
    if (conn.state !== 'connected') return;
    const t = window.setInterval(() => { void window.clippy.pairingState().then(setConn); }, 5000);
    return () => window.clearInterval(t);
  }, [conn.state]);

  // Initial load
  useEffect(() => {
    void loadSettings();
    void refresh().then(() => {
      const first = useClipsStore.getState().clips[0];
      if (first && !useSelectionStore.getState().hash) setByHash(first.hash);
    });
    // Subscribe to clip-new events from main — snap selection to newest.
    const offClip = window.clippy.onClipNew(() => {
      void refresh(filter.search, filter.type, filter.favoritesOnly).then(() => {
        const first = useClipsStore.getState().clips[0];
        if (first) setByHash(first.hash);
      });
    });
    // A clip gained metadata (link preview fetched) — re-list in place.
    const offUpdated = window.clippy.onClipUpdated(() => {
      const f = useFilterStore.getState();
      void refresh(f.search, f.type, f.favoritesOnly);
    });
    // Incognito: hydrate, then re-query on change (event carries only on/off).
    void window.clippy.incognitoState().then(setIncog);
    const offIncog = window.clippy.onIncognitoChanged(() => {
      void window.clippy.incognitoState().then(setIncog);
    });
    // Hydrate + subscribe to connection-state events
    void window.clippy.pairingState().then(setConn);
    const offConn = window.clippy.onConnState((s) => {
      setConn(s);
      // Refresh paired-devices list whenever connection state changes — covers
      // pairings added/removed and (re)connections that flip isConnected.
      window.clippy.listSyncDevices().then((ds) =>
        setSyncDevices(ds.map((d) => ({ deviceId: d.deviceId, name: d.name, isConnected: d.isConnected, lastSeen: d.lastSeen })))
      ).catch(() => {});
    });
    // Initial fetch.
    window.clippy.listSyncDevices().then((ds) =>
      setSyncDevices(ds.map((d) => ({ deviceId: d.deviceId, name: d.name, isConnected: d.isConnected, lastSeen: d.lastSeen })))
    ).catch(() => {});
    // Transfer progress: keep up to 4 most-recent, drop done ones after 1.5s.
    const offTr = window.clippy.onTransferProgress((p) => {
      setTransfers((prev) => {
        const others = prev.filter((t) => t.transferId !== p.transferId);
        return [p, ...others].slice(0, 4);
      });
      if (p.done) {
        window.setTimeout(() => {
          setTransfers((prev) => prev.filter((t) => t.transferId !== p.transferId));
        }, 1500);
      }
    });
    return () => { offClip(); offUpdated(); offIncog(); offConn(); offTr(); };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  // Re-fetch on filter change
  useEffect(() => {
    void refresh(filter.search, filter.type, filter.favoritesOnly).then(() => {
      const cur = useClipsStore.getState().clips;
      const hashes = new Set(cur.map((c) => c.hash));
      const sel = useSelectionStore.getState().hash;
      if (!sel || !hashes.has(sel)) setByHash(cur[0]?.hash ?? null);
    });
  }, [filter.search, filter.type, filter.favoritesOnly, refresh, setByHash]);

  function selectedIndex(): number {
    return clips.findIndex((c) => c.hash === selectedHash);
  }
  function moveSelection(delta: number) {
    if (clips.length === 0) return;
    const cur = Math.max(0, selectedIndex());
    const next = (cur + delta + clips.length) % clips.length;
    setByHash(clips[next].hash);
  }

  function onCardSelect(hash: string, mod?: { ctrlKey: boolean; metaKey: boolean }) {
    if (mod && (mod.ctrlKey || mod.metaKey)) {
      // Ctrl/Cmd-click toggles the clip into the multi-paste selection.
      setMultiSel((prev) => {
        const next = new Set(prev);
        next.has(hash) ? next.delete(hash) : next.add(hash);
        return next;
      });
      return;
    }
    // Plain click: single-select + clear any multi-selection.
    if (multiSel.size) setMultiSel(new Set());
    setByHash(hash);
  }

  async function pasteSelected(shift: boolean) {
    // Multi-paste: join selected clips (DB order) when ≥1 is multi-selected.
    if (multiSel.size > 0) {
      const ids = clips.filter((c) => multiSel.has(c.hash)).map((c) => c.id);
      if (ids.length > 0) {
        try { await window.clippy.hidePanel(); } catch {}
        await new Promise((r) => setTimeout(r, 80));
        try { await window.clippy.pasteManyById(ids, shift); } catch (e) { console.error('paste-many failed', e); }
        setMultiSel(new Set());
        return;
      }
    }
    const i = selectedIndex();
    const c = i >= 0 ? clips[i] : clips[0];
    if (!c) return;
    try {
      await window.clippy.hidePanel();
    } catch {}
    await new Promise((r) => setTimeout(r, 80));
    try {
      await window.clippy.pasteById(c.id, shift);
    } catch (e) {
      console.error('paste failed', e);
    }
  }

  async function pasteClip(c: ClipDto, shift = false) {
    try { await window.clippy.hidePanel(); } catch {}
    await new Promise((r) => setTimeout(r, 80));
    try { await window.clippy.pasteById(c.id, shift); } catch (e) { console.error('paste failed', e); }
  }
  async function openLink(c: ClipDto) {
    if (c.contentType !== 'link') return;
    if (await window.clippy.openExternal(c.preview)) {
      try { await window.clippy.hidePanel(); } catch {}
    } else {
      showToast('Not a web link', 'warn');
    }
  }

  const q = filter.search.trim().toLowerCase();
  const visibleCodes = q ? codes.filter((c) => `${c.issuer} ${c.account} ${c.tags.join(' ')}`.toLowerCase().includes(q)) : codes;
  const selCode = visibleCodes.find((c) => c.id === codeSel) ?? visibleCodes[0] ?? null;
  const masked = sharing || (maskToggle ?? settings?.codesMask ?? false);

  async function pasteCode(id: number, shift = false) {
    const r = await window.clippy.codesPaste(id, shift);
    if (!r.ok) { showToast(r.error ?? 'Paste failed', 'warn'); return; }
    const next = { id, app: r.app, clearsAt: r.clearsAt };
    setPasted(next);
    window.setTimeout(() => setPasted((p) => (p === next ? null : p)), 8000);
  }
  async function copyCode(id: number) {
    const r = await window.clippy.codesCopy(id);
    if (!r.ok) { showToast(r.error ?? 'Copy failed', 'warn'); return; }
    const next = { id, app: null, clearsAt: r.clearsAt };
    setPasted(next);
    window.setTimeout(() => setPasted((p) => (p === next ? null : p)), 8000);
  }
  function openCodes() {
    setCodesFromSettings(false);
    setMode('list');
    filter.setType(null);
    filter.setFavoritesOnly(false);
    setCodesView(true);
  }

  openCodesRef.current = openCodes;
  async function pickColorFlow() {
    showToast('Pick a color from the screen…');
    try { await window.clippy.hidePanel(); } catch {}
    const hex = await window.clippy.pickColor();
    if (hex) { try { await window.clippy.showPanel(); } catch {} showToast(`Picked ${hex.toUpperCase()}`, 'ok'); }
  }
  /** Leave a 2FA sub-view: back to Settings → Two-factor codes, or to the panel. */
  function leaveCodesSub() {
    if (codesFromSettings) { setSettingsSection('Two-factor codes'); setMode('settings'); }
    else setMode('list');
  }

  async function toggleFavoriteSelected() {
    const c = clips[selectedIndex()];
    if (c) await toggleFavorite(c.id);
  }
  async function togglePinSelected() {
    const c = clips[selectedIndex()];
    if (c) await togglePin(c.id);
  }
  async function deleteSelected(force: boolean) {
    const c = clips[selectedIndex()];
    if (c) await deleteClip(c.id, force);
  }
  async function sendSelectedToPeer() {
    const c = clips[selectedIndex()];
    if (!c) return;
    if (conn.state !== 'connected') {
      showToast('No device connected');
      return;
    }
    if (c.contentType !== 'image' && c.contentType !== 'file') {
      showToast('Send-to-phone is for images/files (text auto-syncs already)');
      return;
    }
    showToast(`Sending to ${conn.deviceName ?? 'phone'}…`);
    try {
      const tid = await window.clippy.sendClipToPeer(c.id);
      showToast(tid ? `Sent to ${conn.deviceName ?? 'phone'}` : 'Send failed', tid ? 'ok' : 'warn');
    } catch (e: any) {
      showToast(`Send failed: ${e?.message ?? e}`, 'warn');
    }
  }
  function showToast(msg: string, tone?: 'ok' | 'warn') {
    const next = { msg, tone };
    setToast(next);
    window.setTimeout(() => setToast((t) => (t === next ? null : t)), 2400);
  }
  function openEditor() {
    const c = clips[selectedIndex()];
    if (!c) return;
    if (c.contentType === 'color') {
      setEditingId(c.id);
      setMode('color');
      return;
    }
    if (!['text', 'link', 'code', 'emoji'].includes(c.contentType)) return;
    setEditingId(c.id);
    setMode('edit');
  }

  useEffect(() => {
    async function onKey(e: KeyboardEvent) {
      if (mode === 'edit' || mode === 'import') return; // these views own their keys
      if (mode === 'codes-manage' || mode === 'codes-add') {
        if (e.key === 'Escape' && !(e.target instanceof HTMLInputElement)) { e.preventDefault(); leaveCodesSub(); }
        return;
      }
      if (e.ctrlKey && e.key === ',') { e.preventDefault(); setMode(mode === 'settings' ? 'list' : 'settings'); return; }
      if (e.ctrlKey && (e.key === 'p' || e.key === 'P') && mode !== 'pair') { e.preventDefault(); setMode('pair'); return; }
      if (mode === 'list' && codesView) {
        if (e.target instanceof HTMLInputElement || e.target instanceof HTMLTextAreaElement) return;
        const i = selCode ? visibleCodes.indexOf(selCode) : -1;
        const step = (d: number) => { if (visibleCodes.length) setCodeSel(visibleCodes[(Math.max(0, i) + d + visibleCodes.length) % visibleCodes.length].id); };
        if (e.key === 'Escape') { e.preventDefault(); if (filter.search) filter.setSearch(''); else setCodesView(false); }
        else if (e.key === 'ArrowRight' || e.key === 'ArrowDown') { e.preventDefault(); step(+1); }
        else if (e.key === 'ArrowLeft' || e.key === 'ArrowUp') { e.preventDefault(); step(-1); }
        else if (e.key === 'Enter' && selCode) { e.preventDefault(); await pasteCode(selCode.id, e.shiftKey); }
        else if (e.ctrlKey && (e.key === 'c' || e.key === 'C') && selCode) { e.preventDefault(); await copyCode(selCode.id); }
        else if ((e.key === 'p' || e.key === 'P') && !e.ctrlKey && selCode) { e.preventDefault(); await window.clippy.codesUpdate(selCode.id, { pinned: !selCode.pinned }); void useCodesStore.getState().load(); }
        else if ((e.key === 'm' || e.key === 'M') && !e.ctrlKey) { e.preventDefault(); setMaskToggle(!masked); }
        else if ((e.key === 'n' || e.key === 'N') && !e.ctrlKey) {
          e.preventDefault();
          if (selCode?.kind === 'hotp') { await window.clippy.codesHotpNext(selCode.id); void useCodesStore.getState().tick(); }
          else if (codes.length === 0) setMode('codes-add');
        }
        else if ((e.key === 'i' || e.key === 'I') && !e.ctrlKey && codes.length === 0) { e.preventDefault(); setMode('import'); }
        else if (e.ctrlKey && e.shiftKey && (e.key === 'I' || e.key === 'i')) { e.preventDefault(); setIncog(await window.clippy.toggleIncognito()); }
        else if (e.key === '/') { e.preventDefault(); searchRef.current?.focus(); }
        else if (/^[\w !@#$%^&*()\-=+[\]{};:'",.<>?]$/.test(e.key) && !e.ctrlKey) searchRef.current?.focus();
        return;
      }
      if (mode === 'settings') {
        if (e.key === 'Escape') {
          setMode('list');
          e.preventDefault();
        }
        return;
      }
      if ((mode === 'color' || mode === 'pair') && e.key === 'Escape') {
        e.preventDefault();
        setMode('list');
        setEditingId(null);
        return;
      }
      if (e.target instanceof HTMLInputElement || e.target instanceof HTMLTextAreaElement) return;
      if (e.key === 'Escape') {
        e.preventDefault();
        // First Escape clears a multi-selection; second hides the panel.
        if (multiSel.size > 0) { setMultiSel(new Set()); return; }
        try { await window.clippy.hidePanel(); } catch {}
      } else if (e.key === 'ArrowRight' || e.key === 'ArrowDown') {
        e.preventDefault();
        moveSelection(+1);
      } else if (e.key === 'ArrowLeft' || e.key === 'ArrowUp') {
        e.preventDefault();
        moveSelection(-1);
      } else if (e.key === 'Enter') {
        e.preventDefault();
        await pasteSelected(e.shiftKey);
      } else if (e.key === 'Tab') {
        e.preventDefault();
        e.shiftKey ? filter.cycleTypeReverse() : filter.cycleType();
      } else if (e.key === 'Backspace' && !filter.search) {
        e.preventDefault();
        filter.setType(null);
      } else if (e.key === 'Delete') {
        e.preventDefault();
        await deleteSelected(e.shiftKey);
      } else if (e.ctrlKey && (e.key === 's' || e.key === 'S')) {
        // v0.4 key map: Ctrl S sends (Ctrl Shift S kept as an alias), F favorites.
        e.preventDefault();
        await sendSelectedToPeer();
      } else if ((e.key === 'f' || e.key === 'F') && !e.ctrlKey && !e.metaKey && !e.altKey) {
        e.preventDefault();
        await toggleFavoriteSelected();
      } else if (e.ctrlKey && e.shiftKey && (e.key === 'I' || e.key === 'i')) {
        e.preventDefault();
        setIncog(await window.clippy.toggleIncognito());
      } else if ((e.key === 'p' || e.key === 'P') && !e.ctrlKey && !e.metaKey) {
        e.preventDefault();
        await togglePinSelected();
      } else if (e.key === 'Alt') {
        filter.setFavoritesOnly(!filter.favoritesOnly);
      } else if ((e.key === 'o' || e.key === 'O') && !e.ctrlKey && !e.metaKey) {
        const c = clips[selectedIndex()];
        if (c?.contentType === 'link') { e.preventDefault(); await openLink(c); }
        else searchRef.current?.focus();
      } else if (e.key === 'e' || e.key === 'E') {
        e.preventDefault();
        openEditor();
      } else if (e.key === '/') {
        // `/` is a focus shortcut (Slack/GitHub style) — don't actually type it.
        e.preventDefault();
        searchRef.current?.focus();
      } else if (/^[\w !@#$%^&*()\-=+[\]{};:'",.<>?]$/.test(e.key)) {
        searchRef.current?.focus();
      }
    }
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [mode, clips, selectedHash, filter, multiSel, codesView, codes, visibleCodes, selCode, masked]);

  const selectedClipForEdit = clips.find((c) => c.id === editingId) ?? null;

  const crumbs: Record<Exclude<Mode, 'list'>, string[]> = {
    settings: ['Settings', settingsSection],
    edit: ['Edit clip'],
    color: ['Color', selectedClipForEdit?.preview.toUpperCase() ?? ''],
    pair: ['Pair phone'],
    import: [...(codesFromSettings ? ['Settings'] : []), 'Two-factor codes', 'Import'],
    'codes-manage': [...(codesFromSettings ? ['Settings'] : []), 'Two-factor codes', 'Manage'],
    'codes-add': [...(codesFromSettings ? ['Settings'] : []), 'Two-factor codes', 'Add code'],
  };
  const hints: Hint[] =
    mode === 'edit' ? [[['Ctrl', '↵'], 'Save & paste'], [['Ctrl', 'S'], 'Save'], [['Esc'], 'Cancel']]
    : mode === 'settings' ? [[['↑', '↓'], 'Section'], [['Tab'], 'Next'], [['Space'], 'Toggle'], [['Esc'], 'Back']]
    : mode === 'color' ? [[['1', '–', '4'], 'Copy format'], [['Esc'], 'Back']]
    : mode === 'pair' ? [[['Esc'], 'Back']]
    : mode === 'import' ? [[['↵'], 'Continue'], [['Esc'], 'Back']]
    : mode === 'codes-manage' ? [[['Alt', '↑↓'], 'Reorder'], [['F2'], 'Rename'], [['P'], 'Pin'], [['Del'], 'Delete']]
    : mode === 'codes-add' ? [[['↵'], 'Add'], [['Esc'], 'Cancel']]
    : codesView ? [[['↵'], 'Paste code'], [['Ctrl', 'C'], 'Copy'], [['P'], 'Pin'], [['M'], masked ? 'Unmask' : 'Mask'], ...(selCode?.kind === 'hotp' ? [[['N'], 'Next code']] as Hint[] : [])]
    : multiSel.size > 0 ? [[['↵'], 'Paste all'], [['Ctrl', 'Click'], 'Toggle'], [['Esc'], 'Clear']]
    : [[['↵'], 'Paste'], [['Ctrl', 'S'], 'Send'], [['F'], 'Favorite'], [['E'], 'Edit'], [['Ctrl', 'Click'], 'Multi'], [['/'], 'Search']];
  const connDevice = syncDevices.find((d) => d.name === conn.deviceName) ?? syncDevices[0];
  const connState: ConnChipState = incog.on ? 'paused'
    : conn.state === 'connected' ? 'synced'
    : conn.state === 'connecting' ? 'connecting'
    : conn.state === 'disconnected' ? 'offline'
    : 'unpaired';
  const connAgo = connState === 'synced' ? ago(conn.lastSyncAt, now)
    : connState === 'offline' ? ago(conn.lastSyncAt ?? connDevice?.lastSeen, now)
    : null;
  const total = counts?.all ?? clips.length;
  const resumeIn = incog.endsAt ? Math.max(0, Math.round((incog.endsAt - now) / 1000)) : null;
  const filtered = !!filter.search || !!filter.type || filter.favoritesOnly;

  return (
    <div className={`panel ${incog.on ? 'incognito' : ''}`}>
      <header>
        {mode === 'list' ? (
          <>
            <span className="brand"><Mark size={18} />Clippy</span>
            <SearchBar
              ref={searchRef}
              value={filter.search}
              onChange={(v) => filter.setSearch(v)}
            />
            <div className="chips">
              <FilterChip
                label="All"
                count={total}
                active={!codesView && filter.type === null && !filter.favoritesOnly}
                onClick={() => {
                  setCodesView(false);
                  filter.setType(null);
                  filter.setFavoritesOnly(false);
                }}
              />
              <FilterChip
                label="Favorites"
                count={counts?.favorites ?? null}
                icon={<Star size={13} strokeWidth={1.8} fill={filter.favoritesOnly ? 'currentColor' : 'none'} />}
                active={!codesView && filter.favoritesOnly}
                onClick={() => { setCodesView(false); filter.setFavoritesOnly(!filter.favoritesOnly); }}
              />
              <FilterChip
                label="Codes"
                count={codes.length}
                icon={<Shield size={13} strokeWidth={1.8} />}
                active={codesView}
                onClick={() => (codesView ? setCodesView(false) : openCodes())}
              />
              <span className="chip-sep" />
              {TYPES.map((t) => (
                <FilterChip
                  key={t}
                  label={t[0].toUpperCase() + t.slice(1)}
                  count={counts?.byType[t] ?? 0}
                  active={!codesView && filter.type === t}
                  onClick={() => { setCodesView(false); filter.setType(!codesView && filter.type === t ? null : t); }}
                />
              ))}
            </div>
          </>
        ) : (
          <>
            <span className="back">
              <IconBtn icon={ArrowLeft} label="Back (Esc)" onClick={() => {
                if (mode === 'import' || mode === 'codes-manage' || mode === 'codes-add') leaveCodesSub();
                else { setMode('list'); setEditingId(null); }
              }} />
              <Kbd>Esc</Kbd>
            </span>
            <span className="crumb">
              <Mark size={16} />
              {crumbs[mode].filter(Boolean).map((c, i, all) => (
                <span key={i} className={i === all.length - 1 ? 'cur' : ''}>{i > 0 && <span className="sep">/</span>}{c}</span>
              ))}
            </span>
            <span className="spacer" />
            {mode === 'codes-manage' && (
              <span className="head-acts">
                <Btn sm icon={Plus} kbd="N" onClick={() => setMode('codes-add')}>Add</Btn>
                <Btn sm icon={Upload} kbd="I" onClick={() => setMode('import')}>Import</Btn>
              </span>
            )}
          </>
        )}
        <IconBtn
          icon={EyeOff}
          warn={incog.on}
          label={incog.on ? 'Resume capture (Ctrl Shift I)' : 'Incognito — pause capture (Ctrl Shift I)'}
          onClick={async () => setIncog(await window.clippy.toggleIncognito())}
        />
        <IconBtn
          icon={Pipette}
          label="Pick a color from the screen"
          onClick={() => void pickColorFlow()}
        />
        <IconBtn
          icon={SettingsIcon}
          active={mode === 'settings'}
          label="Settings"
          onClick={() => setMode(mode === 'settings' ? 'list' : 'settings')}
        />
      </header>
      {incog.on && (
        <div className="incog-banner">
          <EyeOff size={14} strokeWidth={1.8} />
          <b>Incognito</b>
          <span className="why">New copies aren’t saved to history or sent to your phone.</span>
          {resumeIn != null && <span className="resume">resumes in {Math.floor(resumeIn / 60)}:{String(resumeIn % 60).padStart(2, '0')}</span>}
          <span className="spacer" />
          <Btn sm kbd="Ctrl ⇧ I" onClick={async () => setIncog(await window.clippy.toggleIncognito())}>Resume capture</Btn>
        </div>
      )}
      <main>
        {mode === 'import' ? (
          <ImportFlow onOpenCodes={openCodes} onCancel={leaveCodesSub} />
        ) : mode === 'codes-manage' ? (
          <ManageCodes codes={codes} onChanged={() => void useCodesStore.getState().load()} />
        ) : mode === 'codes-add' ? (
          <AddCode onAdded={() => { void useCodesStore.getState().load(); if (codesFromSettings) leaveCodesSub(); else openCodes(); }} onCancel={leaveCodesSub} />
        ) : mode === 'list' && codesView ? (
          <CodesView
            codes={visibleCodes}
            now={codesNow}
            selectedId={selCode?.id ?? null}
            masked={masked}
            sharing={sharing}
            showNext={settings?.codesShowNext ?? true}
            pasted={pasted}
            clockNow={now}
            onSelect={setCodeSel}
            onPaste={(id) => void pasteCode(id)}
            onHotpNext={async (id) => { await window.clippy.codesHotpNext(id); void useCodesStore.getState().tick(); }}
            onImport={() => setMode('import')}
            onAdd={() => setMode('codes-add')}
            onManage={() => setMode('codes-manage')}
          />
        ) : mode === 'pair' ? (
          <PairingView onClose={() => setMode('list')} />
        ) : mode === 'settings' ? (
          <SettingsView
            section={settingsSection}
            onSection={setSettingsSection}
            onPair={() => setMode('pair')}
            onImportCodes={() => { setCodesFromSettings(true); setMode('import'); }}
            onAddCode={() => { setCodesFromSettings(true); setMode('codes-add'); }}
            onManageCodes={() => { setCodesFromSettings(true); setMode('codes-manage'); }}
            onToast={(m) => showToast(m, 'ok')}
          />
        ) : mode === 'color' && selectedClipForEdit ? (
          <ColorDetail
            clip={selectedClipForEdit}
            onCopied={(label) => showToast(`Copied ${label}`, 'ok')}
            onPickAnother={() => void pickColorFlow()}
            onBack={() => { setMode('list'); setEditingId(null); }}
          />
        ) : mode === 'edit' && selectedClipForEdit ? (
          <EditPane
            clip={selectedClipForEdit}
            onCancel={() => {
              setMode('list');
              setEditingId(null);
            }}
            onSave={async (_newId, paste) => {
              setMode('list');
              setEditingId(null);
              await refresh(filter.search, filter.type, filter.favoritesOnly);
              if (paste) {
                // pasteSelected will pick the first/most-recent clip (the new one)
                await pasteSelected(false);
              }
            }}
          />
        ) : settings ? (
          <PanelLayout
            layout={settings.layout as any}
            clips={clips}
            selectedHash={selectedHash}
            density={settings.density as any}
            filter={{
              search: filter.search,
              type: filter.type,
              favoritesOnly: filter.favoritesOnly,
            }}
            onSelect={onCardSelect}
            multiSelected={multiSel}
            buildActions={(c) => ({
              onSend: async () => {
                setByHash(c.hash);
                await sendSelectedToPeer();
              },
              sendTargets: syncDevices,
              onSendToDevice: async (deviceId) => {
                try {
                  await window.clippy.sendClipToDevice(c.id, deviceId);
                  const dev = syncDevices.find((d) => d.deviceId === deviceId);
                  showToast(
                    dev?.isConnected
                      ? `Sent to ${dev.name}`
                      : `Queued for ${dev?.name ?? 'device'}`,
                    'ok'
                  );
                } catch (e) {
                  showToast(`Send failed: ${e}`, 'warn');
                }
              },
              onEdit: () => {
                setByHash(c.hash);
                if (['text', 'link', 'code', 'color', 'emoji'].includes(c.contentType)) {
                  setEditingId(c.id);
                  setMode(c.contentType === 'color' ? 'color' : 'edit');
                }
              },
              onToggleFavorite: () => toggleFavorite(c.id),
              onTogglePin: () => togglePin(c.id),
              onDelete: () => deleteClip(c.id, false),
              onRunAction: async (actionId) => {
                const r = await window.clippy.actionRun(c.id, actionId);
                if (!r.ok) showToast(`Action failed: ${r.error ?? 'unknown'}`, 'warn');
                else { try { await window.clippy.hidePanel(); } catch {} }
              },
            })}
            canSend={(c) => conn.state === 'connected' && (c.contentType === 'image' || c.contentType === 'file')}
            onPaste={(c) => void pasteClip(c)}
            onOpen={(c) => void openLink(c)}
            hotkeyPanel={settings.hotkeyPanel}
            onClearSearch={() => filter.setSearch('')}
            onPair={() => setMode('pair')}
            paired={conn.state !== 'unpaired'}
            onSearchCodes={codes.length > 0 ? () => setCodesView(true) : undefined}
          />
        ) : null}
      </main>
      <footer>
        <span className="count">
          {(codesView && mode === 'list') || mode === 'import' || mode === 'codes-manage' || mode === 'codes-add'
            ? <>{q && mode === 'list' ? `${visibleCodes.length} of ${codes.length}` : codes.length} code{codes.length === 1 ? '' : 's'}</>
            : multiSel.size > 0 ? <><b>{multiSel.size}</b> selected</> : filtered ? <>{clips.length} of {total}</> : <>{total} items</>}
        </span>
        <Conn state={connState} device={conn.deviceName ?? connDevice?.name} ago={connAgo} onPair={() => setMode('pair')} />
        <span className="spacer" />
        <Hints items={hints} />
      </footer>
      {toast && (
        <div className="toast-slot">
          <Toast icon={toast.tone === 'ok' ? Check : undefined} tone={toast.tone} title={toast.msg} width={380} />
        </div>
      )}
      <TransferBanner transfers={transfers} />
      <style>{shellCss}</style>
    </div>
  );
}

const shellCss = `
  .panel {
    display: flex; flex-direction: column; height: 100%;
    background: var(--cm-panel-scrim);
    backdrop-filter: blur(24px) saturate(140%);
    border-radius: var(--cm-radius-panel) var(--cm-radius-panel) 0 0;
    border: 1px solid var(--cm-border-subtle);
    border-bottom: none;
    color: var(--cm-text); overflow: hidden; position: relative;
    font-family: var(--cm-font);
  }
  .panel.incognito { border: 1.5px solid color-mix(in srgb, var(--cm-warn) 67%, transparent); border-bottom: none; }
  header {
    display: flex; align-items: center; gap: 12px;
    height: 52px; padding: 0 14px 0 18px;
    border-bottom: 1px solid var(--cm-border-subtle); flex-shrink: 0;
    white-space: nowrap;
  }
  header .brand {
    display: inline-flex; align-items: center; gap: 8px; flex-shrink: 0;
    font-weight: 700; font-size: 14px; color: var(--cm-text); letter-spacing: -0.2px;
  }
  header .chips {
    display: flex; gap: 6px; flex: 1; overflow: hidden; min-width: 0; align-items: center;
  }
  header .chip-sep { width: 1px; height: 18px; background: var(--cm-border-subtle); flex-shrink: 0; }
  header .head-acts { display: inline-flex; gap: 8px; margin-right: 8px; }
  header .back { display: inline-flex; align-items: center; gap: 8px; flex-shrink: 0; }
  header .crumb { display: inline-flex; align-items: center; gap: 8px; font-size: 14px; font-weight: 600; color: var(--cm-text-secondary); min-width: 0; }
  header .crumb > span { display: inline-flex; align-items: center; gap: 8px; }
  header .crumb .cur { color: var(--cm-text); }
  header .crumb .sep { color: var(--cm-text-tertiary); }
  header .spacer, footer .spacer, .incog-banner .spacer { flex: 1; }
  .incog-banner {
    height: 34px; flex-shrink: 0; display: flex; align-items: center; gap: 10px; padding: 0 18px;
    background: repeating-linear-gradient(135deg,
      color-mix(in srgb, var(--cm-warn) 11%, transparent) 0 10px,
      color-mix(in srgb, var(--cm-warn) 7%, transparent) 10px 20px);
    border-bottom: 1px solid color-mix(in srgb, var(--cm-warn) 33%, transparent);
    font-size: 12.5px; font-weight: 500; color: var(--cm-warn-text);
  }
  .incog-banner b { font-weight: 600; }
  .incog-banner .why { color: var(--cm-text-secondary); }
  .incog-banner .resume { font-family: var(--cm-mono); font-size: 11.5px; }
  main { flex: 1; min-height: 0; position: relative; }
  footer {
    height: 36px; padding: 0 18px; display: flex; align-items: center; gap: 12px;
    border-top: 1px solid var(--cm-border-subtle);
    background: color-mix(in srgb, var(--cm-text) 1.5%, transparent); flex-shrink: 0;
    min-width: 0;
  }
  footer .count { font-family: var(--cm-mono); font-size: 11.5px; font-weight: 500; color: var(--cm-text-secondary); white-space: nowrap; }
  footer .count b { color: var(--cm-acc-ink); font-weight: 600; }
  .toast-slot { position: absolute; right: 20px; bottom: 50px; z-index: 50; }
`;
