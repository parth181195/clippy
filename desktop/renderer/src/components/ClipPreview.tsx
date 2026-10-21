import { useEffect, useState, type ReactNode } from 'react';
import { File as FileIcon } from 'lucide-react';
import type { ClipDto } from '../../../electron/ipc-types';
import { Monogram } from './Badge';
import { fileExt, fmtBytes, hashColor, hexRgb, hostOf, isBrowser, sourceName } from '../lib/clipMeta';

/** Loads clip bytes from IPC into an object URL (revoked on unmount). */
export function useBlobUrl(load: () => Promise<Uint8Array | null>, deps: unknown[], type = 'image/png'): string | null {
  const [url, setUrl] = useState<string | null>(null);
  useEffect(() => {
    let alive = true;
    let made: string | null = null;
    load()
      .then((bytes) => {
        if (!alive || !bytes || bytes.length === 0) return;
        // Copy into a fresh ArrayBuffer-backed view (IPC may hand us a Buffer over a shared pool).
        const arr = new Uint8Array(bytes as ArrayLike<number>);
        made = URL.createObjectURL(new Blob([arr], type ? { type } : undefined));
        setUrl(made);
      })
      .catch(() => {});
    return () => {
      alive = false;
      if (made) URL.revokeObjectURL(made);
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, deps);
  return url;
}

/**
 * Image thumbnail strategy (v0.4): tall captures fit inside a blurred
 * backdrop, wide browser captures get a top-anchored crop in a browser frame,
 * everything else covers. The real pixel size is always shown.
 */
function ImagePreview({ clip }: { clip: ClipDto }) {
  const src = useBlobUrl(async () => (await window.clippy.getThumbnail(clip.id)) ?? (await window.clippy.getClipContent(clip.id)), [clip.id]);
  const [dims, setDims] = useState<[number, number] | null>(null);
  if (!src) return <div className="pv-img pv-img-loading" />;
  const tall = dims && dims[1] / dims[0] > 1.25;
  const web = dims && !tall && dims[0] / dims[1] > 1.3 && isBrowser(clip.sourceApp);
  const img = <img src={src} alt="" onLoad={(e) => setDims([e.currentTarget.naturalWidth, e.currentTarget.naturalHeight])} />;
  const tag = dims && <span className="pv-dims">{dims[0]}×{dims[1]}</span>;
  if (tall) {
    return (
      <div className="pv-img pv-img-tall">
        <img className="backdrop" src={src} alt="" />
        <div className="fit">{img}</div>
        {tag}
      </div>
    );
  }
  if (web) {
    return (
      <div className="pv-img pv-img-web">
        <div className="chrome"><i /><i /><i /><span>{sourceName(clip.sourceApp)}</span></div>
        <div className="page">{img}<div className="fade" /></div>
        {tag}
      </div>
    );
  }
  return <div className="pv-img pv-img-cover">{img}{tag}</div>;
}

function LinkPreview({ clip, big }: { clip: ClipDto; big?: boolean }) {
  const url = clip.preview.trim();
  const host = hostOf(url);
  const favicon = useBlobUrl(async () => (clip.hasFavicon ? window.clippy.getFavicon(clip.id) : null), [clip.id, clip.hasFavicon], '');
  const bare = url.replace(/^https?:\/\//i, '');
  return (
    <div className={`pv-link ${big ? 'big' : ''}`}>
      <div className="host">
        {favicon ? <img className="fav" src={favicon} alt="" /> : <Monogram name={host} color={hashColor(host)} size={18} />}
        <span>{host}</span>
      </div>
      {clip.linkTitle ? (
        <>
          <div className="title">{clip.linkTitle}</div>
          <div className="url">{bare}</div>
        </>
      ) : (
        <div className="title url-only">{bare}</div>
      )}
    </div>
  );
}

const KW = /^(const|let|var|function|return|if|else|for|while|import|from|export|default|async|await|new|class|extends|interface|type|fn|mut|pub|impl|use|def|self|true|false|null|undefined|None|sudo|cargo|npm|npx|git|cd|ls|cat|echo|export|journalctl|systemctl|docker|curl|SELECT|FROM|WHERE|INSERT|UPDATE|CREATE|TABLE)$/;

/** Tiny tokenizer: keywords, strings, comments, flags, numbers, punctuation. */
function highlight(code: string): ReactNode {
  const out: ReactNode[] = [];
  const re = /(\/\/[^\n]*|#[^\n]*)|(['"`])(?:\\.|(?!\2)[^\\\n])*\2|(--?[A-Za-z][\w-]*)|(\b\d+(?:\.\d+)?\b)|([A-Za-z_$][\w$]*)|([(){}[\].,;:])|(\s+|.)/g;
  let m: RegExpExecArray | null;
  let i = 0;
  while ((m = re.exec(code))) {
    const v = m[0];
    const cls = m[1] ? 'c' : m[2] ? 's' : m[3] ? 'f' : m[4] ? 'n' : m[5] ? (KW.test(v) ? 'k' : 'i') : m[6] ? 'p' : '';
    out.push(cls ? <span key={i++} className={`hl-${cls}`}>{v}</span> : v);
  }
  return out;
}

export function ClipPreview({ clip, big }: { clip: ClipDto; big?: boolean }) {
  const ct = clip.contentType;
  let body: ReactNode;
  if (ct === 'image') body = <ImagePreview clip={clip} />;
  else if (ct === 'link') body = <LinkPreview clip={clip} big={big} />;
  else if (ct === 'code') body = <pre className={`pv-code ${big ? 'big' : ''}`}>{highlight(clip.preview)}</pre>;
  else if (ct === 'color') {
    const rgb = hexRgb(clip.preview);
    body = (
      <div className="pv-color">
        <div className="sw" style={{ background: clip.preview.trim() }} />
        <div>
          <div className="hex">{clip.preview.trim().toUpperCase()}</div>
          {rgb && <div className="rgb">rgb({rgb.join(', ')})</div>}
        </div>
      </div>
    );
  } else if (ct === 'emoji') body = <div className={`pv-emoji ${big ? 'big' : ''}`}>{clip.preview}</div>;
  else if (ct === 'file') {
    body = (
      <div className="pv-file">
        <div className="glyph"><FileIcon size={34} strokeWidth={1.2} /><span className="ext">{fileExt(clip.preview, clip.mime)}</span></div>
        <div>
          <div className="name">{clip.preview}</div>
          <div className="size">{fmtBytes(clip.byteSize)}</div>
        </div>
      </div>
    );
  } else body = <div className={`pv-text ${big ? 'big' : ''}`}>{clip.preview}</div>;
  return <>{body}<style>{css}</style></>;
}

const css = `
  .pv-img { position: relative; height: 100%; border-radius: 9px; overflow: hidden; background: var(--cm-surface-sunken); border: 1px solid var(--cm-border-subtle); box-sizing: border-box; }
  .pv-img-loading { background: linear-gradient(135deg, color-mix(in srgb, var(--cm-accent) 12%, var(--cm-surface-sunken)), var(--cm-surface-sunken) 60%); }
  .pv-img img { display: block; }
  .pv-img-cover img { width: 100%; height: 100%; object-fit: cover; }
  .pv-img-tall .backdrop { position: absolute; inset: -20px; width: calc(100% + 40px); height: calc(100% + 40px); object-fit: cover; filter: blur(16px); opacity: .55; }
  .pv-img-tall .fit { position: relative; height: 100%; display: flex; justify-content: center; padding: 8px 0; box-sizing: border-box; }
  .pv-img-tall .fit img { height: 100%; width: auto; max-width: 100%; object-fit: contain; border-radius: 6px; box-shadow: 0 4px 14px rgba(0,0,0,.4); }
  .pv-img-web { display: flex; flex-direction: column; }
  .pv-img-web .chrome { height: 16px; flex-shrink: 0; display: flex; align-items: center; gap: 3px; padding: 0 6px; background: #24242F; }
  :root[data-theme='light'] .pv-img-web .chrome { background: #E5E5EC; }
  .pv-img-web .chrome i { width: 4px; height: 4px; border-radius: 2px; background: #E95678; }
  .pv-img-web .chrome i:nth-child(2) { background: #E6BC6C; }
  .pv-img-web .chrome i:nth-child(3) { background: #7CE8B5; }
  .pv-img-web .chrome span { font: 500 8px var(--cm-mono); color: var(--cm-text-secondary); margin-left: 4px; }
  .pv-img-web .page { flex: 1; min-height: 0; position: relative; }
  .pv-img-web .page img { width: 100%; height: 100%; object-fit: cover; object-position: top; }
  .pv-img-web .fade { position: absolute; left: 0; right: 0; bottom: 0; height: 28px; background: linear-gradient(transparent, var(--cm-surface-sunken)); }
  .pv-dims { position: absolute; right: 6px; bottom: 6px; padding: 2px 5px; border-radius: 4px; background: rgba(0,0,0,.6); color: #fff; font: 600 9px var(--cm-mono); letter-spacing: .3px; }

  .pv-link { display: flex; flex-direction: column; gap: 8px; min-width: 0; }
  .pv-link .host { display: flex; align-items: center; gap: 7px; min-width: 0; }
  .pv-link .host .fav { width: 18px; height: 18px; border-radius: 4.7px; object-fit: contain; flex-shrink: 0; }
  .pv-link .host span { font: 500 11.5px var(--cm-mono); color: var(--cm-text-secondary); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .pv-link .title { font-size: 13px; font-weight: 500; line-height: 1.4; color: var(--cm-text); text-wrap: pretty;
    display: -webkit-box; -webkit-line-clamp: 3; -webkit-box-orient: vertical; overflow: hidden; word-break: break-word; }
  .pv-link .title.url-only { word-break: break-all; -webkit-line-clamp: 5; }
  .pv-link .url { font: 400 11px/1.45 var(--cm-mono); color: var(--cm-text-secondary); word-break: break-all;
    display: -webkit-box; -webkit-line-clamp: 2; -webkit-box-orient: vertical; overflow: hidden; }
  .pv-link.big .title { font-size: 17px; }

  .pv-code { margin: 0; height: 100%; overflow: hidden; font: 400 11.5px/1.55 var(--cm-mono); color: var(--cm-text); white-space: pre;
    font-variant-ligatures: none; font-feature-settings: "calt" 0, "liga" 0; }
  .pv-code.big { font-size: 13px; white-space: pre-wrap; }
  .hl-k { color: #C792EA; } .hl-s { color: #7CE8B5; } .hl-f { color: #FFCB6B; } .hl-n { color: #FFCB6B; }
  .hl-c { color: var(--cm-text-tertiary); font-style: italic; } .hl-p { color: var(--cm-text-secondary); } .hl-i { color: var(--cm-text); }
  :root[data-theme='light'] .hl-k { color: #7A4FA6; }
  :root[data-theme='light'] .hl-s { color: #2F7F4F; }
  :root[data-theme='light'] .hl-f, :root[data-theme='light'] .hl-n { color: #A36800; }

  .pv-color { display: flex; flex-direction: column; gap: 10px; height: 100%; }
  .pv-color .sw { flex: 1; border-radius: 9px; box-shadow: inset 0 0 0 1px rgba(255,255,255,.08); min-height: 24px; }
  .pv-color .hex { font: 600 13px var(--cm-mono); letter-spacing: .4px; color: var(--cm-text); }
  .pv-color .rgb { font: 400 11px var(--cm-mono); color: var(--cm-text-secondary); margin-top: 2px; }

  .pv-emoji { height: 100%; display: flex; align-items: center; justify-content: center; font-size: 60px; line-height: 1; }
  .pv-emoji.big { font-size: 96px; }

  .pv-file { display: flex; flex-direction: column; gap: 10px; height: 100%; }
  .pv-file .glyph { position: relative; flex: 1; min-height: 40px; border-radius: 9px; background: var(--cm-surface-sunken); border: 1px dashed var(--cm-border-strong);
    display: flex; align-items: center; justify-content: center; color: var(--cm-text-secondary); }
  .pv-file .ext { position: absolute; margin-top: 22px; padding: 1px 5px; border-radius: 3px; background: #D9B493; color: #16161F; font: 700 8px var(--cm-mono); }
  .pv-file .name { font-size: 12.5px; font-weight: 500; color: var(--cm-text); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .pv-file .size { font: 400 11px var(--cm-mono); color: var(--cm-text-secondary); margin-top: 2px; }

  .pv-text { font-size: 13px; line-height: 1.5; color: var(--cm-text); white-space: pre-wrap; word-break: break-word;
    display: -webkit-box; -webkit-line-clamp: 8; -webkit-box-orient: vertical; overflow: hidden; }
  .pv-text.big { font-size: 15px; -webkit-line-clamp: 7; }
`;
