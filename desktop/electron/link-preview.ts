import { lookup } from 'node:dns/promises';
import { isIP } from 'node:net';
import type { Db } from './db';

// Rich link previews (PRD F9): title + favicon for link clips. Opt-in via the
// `linkPreviewsEnabled` setting — when off, nothing here runs and no network
// request is made. One attempt per clip; the outcome is cached in
// link_previews with a status and never retried.

const TIMEOUT_MS = 3000;
const MAX_HTML = 512 * 1024;
const MAX_ICON = 100 * 1024;
const MAX_REDIRECTS = 3;

export type PreviewStatus = 'ok' | 'timeout' | 'error' | 'blocked';

/** True for loopback, private, link-local, CGNAT, multicast and unspecified addresses. */
export function isPrivateAddress(addr: string): boolean {
  const v = isIP(addr);
  if (v === 4) {
    const [a, b] = addr.split('.').map(Number);
    return a === 0 || a === 10 || a === 127 || a >= 224 ||
      (a === 100 && b >= 64 && b <= 127) ||
      (a === 169 && b === 254) ||
      (a === 172 && b >= 16 && b <= 31) ||
      (a === 192 && b === 168);
  }
  if (v === 6) {
    const s = addr.toLowerCase();
    if (s === '::' || s === '::1') return true;
    const mapped = /^::ffff:(\d+\.\d+\.\d+\.\d+)$/.exec(s);
    if (mapped) return isPrivateAddress(mapped[1]);
    return /^f[cd]/.test(s) || /^fe[89ab]/.test(s) || /^ff/.test(s);
  }
  return true; // not an IP at all → refuse
}

/** Refuses non-http(s) URLs and hosts that resolve to any private address. */
async function assertPublic(url: URL): Promise<void> {
  if (url.protocol !== 'http:' && url.protocol !== 'https:') throw new BlockedError();
  const host = url.hostname.replace(/^\[|\]$/g, '');
  if (host === 'localhost' || host.endsWith('.localhost') || host.endsWith('.local')) throw new BlockedError();
  const addrs = isIP(host) ? [{ address: host }] : await lookup(host, { all: true });
  if (addrs.length === 0 || addrs.some((a) => isPrivateAddress(a.address))) throw new BlockedError();
}

class BlockedError extends Error {}

/** fetch() with per-hop SSRF checks, a deadline and a body-size cap. */
async function fetchCapped(start: string, cap: number, signal: AbortSignal): Promise<{ url: URL; body: Buffer; type: string }> {
  let url = new URL(start);
  for (let hop = 0; hop <= MAX_REDIRECTS; hop++) {
    await assertPublic(url);
    const res = await fetch(url, { redirect: 'manual', signal, headers: { 'user-agent': 'Clippy link preview', accept: 'text/html,image/*;q=0.9,*/*;q=0.5' } });
    const loc = res.headers.get('location');
    if (res.status >= 300 && res.status < 400 && loc) {
      url = new URL(loc, url);
      continue;
    }
    if (!res.ok || !res.body) throw new Error(`HTTP ${res.status}`);
    const chunks: Buffer[] = [];
    let size = 0;
    const reader = res.body.getReader();
    while (size < cap) {
      const { done, value } = await reader.read();
      if (done) break;
      chunks.push(Buffer.from(value));
      size += value.byteLength;
    }
    void reader.cancel().catch(() => {});
    return { url, body: Buffer.concat(chunks).subarray(0, cap), type: res.headers.get('content-type') ?? '' };
  }
  throw new Error('too many redirects');
}

const decodeEntities = (s: string) =>
  s.replace(/&(#x?[\da-f]+|amp|lt|gt|quot|apos|#39);/gi, (_, e: string) => {
    const k = e.toLowerCase();
    if (k === 'amp') return '&'; if (k === 'lt') return '<'; if (k === 'gt') return '>';
    if (k === 'quot') return '"'; if (k === 'apos' || k === '#39') return "'";
    const n = k.startsWith('#x') ? parseInt(k.slice(2), 16) : parseInt(k.slice(1), 10);
    return Number.isFinite(n) ? String.fromCodePoint(n) : _;
  });

/** Pulls title (og:title, then <title>), description and the best icon href out of an HTML head. */
export function parseHtmlMeta(html: string): { title: string | null; description: string | null; iconHref: string | null } {
  const head = html.slice(0, MAX_HTML);
  const meta = (prop: string) => {
    for (const tag of head.match(/<meta\b[^>]*>/gi) ?? []) {
      const key = /(?:property|name)\s*=\s*["']([^"']+)["']/i.exec(tag)?.[1]?.toLowerCase();
      if (key === prop) return /content\s*=\s*["']([^"']*)["']/i.exec(tag)?.[1] ?? null;
    }
    return null;
  };
  const rawTitle = meta('og:title') ?? /<title[^>]*>([\s\S]*?)<\/title>/i.exec(head)?.[1] ?? null;
  const rawDesc = meta('og:description') ?? meta('description');
  let iconHref: string | null = null;
  for (const tag of head.match(/<link\b[^>]*>/gi) ?? []) {
    const rel = /rel\s*=\s*["']([^"']+)["']/i.exec(tag)?.[1]?.toLowerCase() ?? '';
    const href = /href\s*=\s*["']([^"']+)["']/i.exec(tag)?.[1];
    if (!href || !rel.split(/\s+/).some((r) => r === 'icon' || r === 'apple-touch-icon')) continue;
    // Prefer a raster apple-touch-icon / png over svg/ico when several are offered.
    if (!iconHref || rel.includes('apple-touch-icon') || /\.png(\?|$)/i.test(href)) iconHref = href;
  }
  const clean = (s: string | null, max: number) => (s ? decodeEntities(s).replace(/\s+/g, ' ').trim().slice(0, max) || null : null);
  return { title: clean(rawTitle, 300), description: clean(rawDesc, 500), iconHref };
}

export class LinkPreviews {
  private inflight = new Set<number>();

  constructor(private deps: { db: Db; enabled: () => boolean; onUpdated: (clipId: number) => void }) {}

  /** Fetch a preview for one link clip, once. No-op when disabled or already attempted. */
  async ensure(clipId: number): Promise<void> {
    if (!this.deps.enabled() || this.inflight.has(clipId)) return;
    const raw = this.deps.db.raw();
    const row = raw.prepare(
      `SELECT c.preview AS url FROM clips c
       WHERE c.id = ? AND c.content_type = 'link'
         AND NOT EXISTS (SELECT 1 FROM link_previews lp WHERE lp.clip_id = c.id)`
    ).get(clipId) as { url: string } | undefined;
    if (!row) return;
    this.inflight.add(clipId);
    let status: PreviewStatus = 'error';
    let title: string | null = null;
    let description: string | null = null;
    let icon: Buffer | null = null;
    const signal = AbortSignal.timeout(TIMEOUT_MS);
    try {
      const page = await fetchCapped(row.url.trim(), MAX_HTML, signal);
      if (/html/i.test(page.type)) {
        const m = parseHtmlMeta(page.body.toString('utf8'));
        title = m.title;
        description = m.description;
        const iconUrl = new URL(m.iconHref ?? '/favicon.ico', page.url);
        try {
          const ic = await fetchCapped(iconUrl.href, MAX_ICON, signal);
          if (/^image\//i.test(ic.type) && ic.body.length > 0) icon = ic.body;
        } catch {}
      }
      status = 'ok';
    } catch (e) {
      status = e instanceof BlockedError ? 'blocked' : signal.aborted ? 'timeout' : 'error';
    } finally {
      this.inflight.delete(clipId);
    }
    raw.prepare(
      `INSERT OR REPLACE INTO link_previews(clip_id, title, description, favicon_png, og_image, fetched_at, status)
       VALUES (?, ?, ?, ?, NULL, ?, ?)`
    ).run(clipId, title, description, icon, Date.now(), status);
    if (status === 'ok') this.deps.onUpdated(clipId);
  }

  /** After the setting is switched on: fetch previews for the most recent link clips. */
  async backfill(limit = 60): Promise<void> {
    if (!this.deps.enabled()) return;
    const ids = (this.deps.db.raw().prepare(
      `SELECT id FROM clips c WHERE content_type = 'link'
         AND NOT EXISTS (SELECT 1 FROM link_previews lp WHERE lp.clip_id = c.id)
       ORDER BY created_at DESC LIMIT ?`
    ).all(limit) as Array<{ id: number }>).map((r) => r.id);
    for (const id of ids) await this.ensure(id);
  }
}
