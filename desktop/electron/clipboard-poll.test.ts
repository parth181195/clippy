import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { startPolling, type ClipboardReader, type PollHandle } from './clipboard-poll';

// Every image-data read on Chromium's X11 clipboard leaks native memory
// (~0.5 GB/h at a 300 ms poll — the 14 GB RSS SIGTRAP crash). These tests pin
// the invariant that image bytes are fetched only when something changed.

function fakeClipboard(init: { text?: string; formats?: string[]; png?: string }) {
  const state = { text: init.text ?? '', formats: init.formats ?? [], png: init.png ?? '' };
  const reader: ClipboardReader = {
    readText: vi.fn(() => state.text),
    availableFormats: vi.fn(() => state.formats),
    readImage: vi.fn(() => ({
      isEmpty: () => state.png === '',
      toPNG: () => Buffer.from(state.png),
    })),
  };
  return { state, reader };
}

const INTERVAL = 300;

describe('startPolling', () => {
  let handle: PollHandle | null = null;
  beforeEach(() => vi.useFakeTimers());
  afterEach(() => {
    handle?.stop();
    handle = null;
    vi.useRealTimers();
  });

  it('reads image data once while an unchanged image sits on the clipboard', () => {
    const { reader } = fakeClipboard({ formats: ['image/png'], png: 'A' });
    const events: unknown[] = [];
    handle = startPolling(INTERVAL, () => false, (e) => events.push(e), { reader, imageRecheckMs: 60_000 });

    vi.advanceTimersByTime(INTERVAL * 50);

    expect(reader.readImage).toHaveBeenCalledTimes(1);
    expect(events).toHaveLength(1);
    // Text is cheap and leak-free — still polled every tick.
    expect(reader.readText).toHaveBeenCalledTimes(50);
  });

  it('re-reads the image when the available formats change', () => {
    const { state, reader } = fakeClipboard({ text: 'hi', formats: ['text/plain'] });
    handle = startPolling(INTERVAL, () => false, () => {}, { reader, imageRecheckMs: 60_000 });

    vi.advanceTimersByTime(INTERVAL * 5);
    expect(reader.readImage).not.toHaveBeenCalled();

    state.formats = ['image/png'];
    state.png = 'A';
    vi.advanceTimersByTime(INTERVAL * 5);
    expect(reader.readImage).toHaveBeenCalledTimes(1);
  });

  it('re-reads on markChanged() and then trusts the shell instead of rechecking', () => {
    const { state, reader } = fakeClipboard({ formats: ['image/png'], png: 'A' });
    const events: Array<{ kind: string }> = [];
    handle = startPolling(INTERVAL, () => false, (e) => events.push(e), { reader, imageRecheckMs: 1_000 });

    vi.advanceTimersByTime(INTERVAL);
    expect(reader.readImage).toHaveBeenCalledTimes(1);

    // Same formats, new image (screenshot → screenshot): the shell's
    // owner-changed signal is what tells us.
    state.png = 'B';
    handle.markChanged();
    vi.advanceTimersByTime(INTERVAL);
    expect(reader.readImage).toHaveBeenCalledTimes(2);
    expect(events.map((e) => e.kind)).toEqual(['image', 'image']);

    // Shell-driven from here on: no periodic recheck.
    vi.advanceTimersByTime(10_000);
    expect(reader.readImage).toHaveBeenCalledTimes(2);
  });

  it('falls back to a periodic image recheck when no shell signal ever arrives', () => {
    const { reader } = fakeClipboard({ formats: ['image/png'], png: 'A' });
    handle = startPolling(INTERVAL, () => false, () => {}, { reader, imageRecheckMs: 3_000 });

    vi.advanceTimersByTime(9_000);
    // First read on the formats change, then one per 3 s.
    expect(reader.readImage).toHaveBeenCalledTimes(3);
  });

  it('never emits text marked with ignoreText (a pasted 2FA code)', () => {
    const { state, reader } = fakeClipboard({ text: 'hello' });
    const events: Array<{ kind: string; content?: string }> = [];
    handle = startPolling(INTERVAL, () => false, (e) => events.push(e), { reader });
    vi.advanceTimersByTime(INTERVAL);
    expect(events.map((e) => e.content)).toEqual(['hello']);

    handle.ignoreText('482913');
    state.text = '482913';
    vi.advanceTimersByTime(INTERVAL * 5);
    expect(events).toHaveLength(1);

    // The next real copy is captured normally — the ignore was one-shot.
    state.text = 'world';
    vi.advanceTimersByTime(INTERVAL);
    state.text = '482913';
    vi.advanceTimersByTime(INTERVAL);
    expect(events.map((e) => e.content)).toEqual(['hello', 'world', '482913']);
  });

  it('skips copies flagged sensitive by a password manager', () => {
    const { state, reader } = fakeClipboard({ text: 'hunter2', formats: ['text/plain', 'x-kde-passwordManagerHint'] });
    const events: Array<{ content?: string }> = [];
    let skip = true;
    handle = startPolling(INTERVAL, () => false, (e) => events.push(e), { reader, skipSensitive: () => skip });
    vi.advanceTimersByTime(INTERVAL * 3);
    expect(events).toHaveLength(0);

    // Turning the setting off doesn't retro-capture the secret still on the clipboard.
    skip = false;
    vi.advanceTimersByTime(INTERVAL * 3);
    expect(events).toHaveLength(0);

    state.text = 'ordinary';
    state.formats = ['text/plain'];
    vi.advanceTimersByTime(INTERVAL);
    expect(events.map((e) => e.content)).toEqual(['ordinary']);
  });

  it('skips everything while paused', () => {
    const { reader } = fakeClipboard({ text: 'x', formats: ['image/png'], png: 'A' });
    handle = startPolling(INTERVAL, () => true, () => {}, { reader });

    vi.advanceTimersByTime(INTERVAL * 10);
    expect(reader.readText).not.toHaveBeenCalled();
    expect(reader.readImage).not.toHaveBeenCalled();
  });
});
