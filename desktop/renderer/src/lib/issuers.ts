import { hashColor } from './clipMeta';

// Brand colours for common 2FA issuers (monogram tiles); unknown issuers get a
// stable hashed colour.
const BRANDS: [RegExp, string][] = [
  [/github/, '#24292F'], [/gitlab/, '#FC6D26'], [/bitbucket|atlassian|jira/, '#0052CC'],
  [/google|gmail/, '#1A73E8'], [/microsoft|outlook|azure|xbox/, '#0078D4'], [/apple|icloud/, '#1D1D1F'],
  [/cloudflare/, '#F38020'], [/aws|amazon/, '#232F3E'], [/digitalocean/, '#0080FF'], [/hetzner/, '#D50C2D'],
  [/vercel/, '#111111'], [/netlify/, '#00AD9F'], [/heroku/, '#430098'], [/firebase/, '#FFA000'],
  [/proton/, '#6D4AFF'], [/fastmail/, '#0067B9'], [/tuta/, '#850122'],
  [/steam/, '#1B2838'], [/epic/, '#313131'], [/twitch/, '#9146FF'], [/discord/, '#5865F2'],
  [/slack/, '#4A154B'], [/notion/, '#111111'], [/figma/, '#A259FF'], [/linear/, '#5E6AD2'],
  [/facebook|meta|instagram|whatsapp/, '#0866FF'], [/twitter|^x$/, '#111111'], [/reddit/, '#FF4500'], [/linkedin/, '#0A66C2'],
  [/bitwarden/, '#175DDC'], [/1password/, '#0572EC'], [/ente/, '#8E5CF7'], [/okta/, '#007DC1'],
  [/npm/, '#CB3837'], [/docker/, '#1D63ED'], [/pypi/, '#3775A9'],
  [/paypal/, '#003087'], [/stripe/, '#635BFF'], [/coinbase/, '#0052FF'], [/binance/, '#C99400'], [/kraken/, '#5741D9'],
  [/zoom/, '#2D8CFF'], [/dropbox/, '#0061FF'], [/yubi/, '#5E8C00'],
];

export function issuerColor(issuer: string): string {
  const s = issuer.toLowerCase();
  for (const [re, c] of BRANDS) if (re.test(s)) return c;
  return hashColor(issuer);
}

/** "482913" → "482 913"; other lengths unchanged. */
export const groupCode = (c: string) => (c.length === 6 ? `${c.slice(0, 3)} ${c.slice(3)}` : c.length === 8 ? `${c.slice(0, 4)} ${c.slice(4)}` : c);
