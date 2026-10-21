import { describe, expect, it, vi } from 'vitest';

vi.mock('electron', () => ({ app: { isPackaged: true, getVersion: () => '0.3.1', getAppPath: () => '/nonexistent' } }));

import { compareSemver } from './app-info';

describe('compareSemver', () => {
  it.each([
    ['0.4.0', '0.3.1', 1],
    ['0.10.0', '0.9.3', 1],
    ['v0.3.1', '0.3.1', 0],
    ['0.3', '0.3.0', 0],
    ['0.3.1', '0.4.0', -1],
    ['0.4.0-beta.1', '0.4.0', -1],
    ['0.4.0', '0.4.0-rc.2', 1],
    ['0.4.0-beta.2', '0.4.0-beta.1', 1],
  ])('%s vs %s → %i', (a, b, want) => expect(compareSemver(a, b)).toBe(want));
});
