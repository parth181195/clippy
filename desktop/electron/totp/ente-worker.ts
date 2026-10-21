import { isMainThread, parentPort, Worker, workerData } from 'node:worker_threads';
import { decryptEnteExport, WrongPasswordError } from './ente';

// Argon2id at Ente's default 1 GiB / 4 ops takes ~4 s and ~1.1 GB of RAM, so
// decryption runs in a throwaway worker thread rather than on Electron's main
// thread. The worker is this same compiled file (dist-electron/totp/ente-worker.js):
// `new Worker(__filename)` re-enters it and the branch below takes the job.
// Electron's worker_threads can load scripts straight from app.asar (checked
// on Electron 32), so packaged builds need no asarUnpack for this.

const JOB_TAG = 'clippy:ente-decrypt';

interface Job {
  tag: typeof JOB_TAG;
  json: string;
  password: string;
}

type Reply = { ok: true; text: string } | { ok: false; wrongPassword: boolean; message: string };

// Match on the tag, not just !isMainThread, so a worker that merely imports
// this module for another purpose isn't hijacked.
if (!isMainThread && parentPort && (workerData as Partial<Job> | null)?.tag === JOB_TAG) {
  const port = parentPort;
  const job = workerData as Job;
  decryptEnteExport(job.json, job.password).then(
    (text) => port.postMessage({ ok: true, text } satisfies Reply),
    (e: unknown) =>
      port.postMessage({
        ok: false,
        wrongPassword: e instanceof WrongPasswordError,
        message: e instanceof Error ? e.message : String(e),
      } satisfies Reply),
  );
}

/**
 * Decrypt an Ente encrypted export off the main thread. Rejects with
 * WrongPasswordError for a bad password, Error for anything else (malformed
 * file, worker crash, timeout). One worker per call; it's terminated after.
 */
export function decryptInWorker(json: string, password: string, timeoutMs = 60_000): Promise<string> {
  // Under vitest/ts-node this module is the .ts source, which a Worker can't
  // run; tests load the compiled .js instead (see ente.test.ts).
  if (/\.[cm]?tsx?$/i.test(__filename)) {
    return Promise.reject(new Error('decryptInWorker must run from the compiled .js build.'));
  }
  return new Promise<string>((resolve, reject) => {
    let settled = false;
    const job: Job = { tag: JOB_TAG, json, password };
    const worker = new Worker(__filename, { workerData: job });

    const finish = (err: Error | null, text = ''): void => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      worker.terminate().catch(() => undefined);
      if (err) reject(err);
      else resolve(text);
    };

    const timer = setTimeout(
      () => finish(new Error(`Decryption timed out after ${Math.round(timeoutMs / 1000)} s.`)),
      timeoutMs,
    );

    worker.once('message', (m: Reply) => {
      if (m.ok) finish(null, m.text);
      else finish(m.wrongPassword ? new WrongPasswordError(m.message) : new Error(m.message));
    });
    worker.once('error', (e) => finish(e instanceof Error ? e : new Error(String(e))));
    worker.once('exit', (code) => finish(new Error(`Decryption worker exited unexpectedly (code ${code}).`)));
  });
}
