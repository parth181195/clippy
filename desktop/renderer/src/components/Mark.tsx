/** Clippy logo mark: an accent clipboard with a text-ink clip and on-accent lines. */
export function Mark({ size = 18 }: { size?: number }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="none" style={{ flexShrink: 0, display: 'block' }} aria-hidden>
      <rect x="4.5" y="5" width="15" height="17" rx="2.5" fill="var(--cm-accent)" stroke="var(--cm-acc-ink)" strokeWidth="1" />
      <rect x="8" y="2.5" width="8" height="4.5" rx="1.2" fill="var(--cm-text)" />
      <path d="M8 12h8M8 15.5h6M8 19h4" stroke="var(--cm-on-acc)" strokeWidth="1.6" strokeLinecap="round" />
    </svg>
  );
}

/** Small accent-ink spinner. */
export function Spin({ size = 12 }: { size?: number }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" style={{ animation: 'cm-spin .9s linear infinite', flexShrink: 0 }} aria-hidden>
      <circle cx="12" cy="12" r="9" fill="none" stroke="var(--cm-text-secondary)" strokeOpacity=".25" strokeWidth="3" />
      <path d="M21 12a9 9 0 0 0-9-9" fill="none" stroke="var(--cm-acc-ink)" strokeWidth="3" strokeLinecap="round" />
    </svg>
  );
}
