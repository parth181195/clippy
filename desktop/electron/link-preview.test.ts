import { describe, expect, it } from 'vitest';
import { isPrivateAddress, parseHtmlMeta } from './link-preview';

describe('isPrivateAddress', () => {
  it.each([
    '127.0.0.1', '10.1.2.3', '172.16.0.1', '172.31.255.255', '192.168.1.10',
    '169.254.169.254', '100.64.0.1', '0.0.0.0', '224.0.0.251',
    '::1', '::', 'fc00::1', 'fd12:3456::1', 'fe80::1', '::ffff:192.168.0.1', 'not-an-ip',
  ])('refuses %s', (a) => expect(isPrivateAddress(a)).toBe(true));

  it.each(['1.1.1.1', '172.32.0.1', '100.128.0.1', '93.184.216.34', '2606:4700::1111', '::ffff:8.8.8.8'])(
    'allows %s',
    (a) => expect(isPrivateAddress(a)).toBe(false),
  );
});

describe('parseHtmlMeta', () => {
  it('prefers og:title and decodes entities', () => {
    const m = parseHtmlMeta(`<html><head>
      <title>Fallback</title>
      <meta property="og:title" content="Building a 3D badge &amp; more">
      <meta name="description" content="  A   post  ">
    </head></html>`);
    expect(m.title).toBe('Building a 3D badge & more');
    expect(m.description).toBe('A post');
  });

  it('falls back to <title> and picks a raster icon over svg', () => {
    const m = parseHtmlMeta(`<head><title>
      GitHub &#8211; clippy</title>
      <link rel="icon" href="/favicon.svg">
      <link rel="shortcut icon" href="/icon-32.png">
    </head>`);
    expect(m.title).toBe('GitHub – clippy');
    expect(m.iconHref).toBe('/icon-32.png');
  });

  it('returns nulls for a page with no metadata', () => {
    expect(parseHtmlMeta('<body>hi</body>')).toEqual({ title: null, description: null, iconHref: null });
  });
});
