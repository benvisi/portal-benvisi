// Subprocess supervision for the batch: process-tree cleanup on timeout and
// bounded retries with backoff for transient acquisition failures.

import { execFile } from "node:child_process";

// Worker exit codes understood by lote.mjs.
export const EXIT_SESSION_INIT = 3; // acquire.mjs could not open the storefront session
export const EXIT_TIMEOUT = 124; // supervisor killed the worker after its time limit

// Transient acquisition failures: retried with backoff, then the run stops.
export const TRANSIENT_EXIT_CODES = Object.freeze([EXIT_SESSION_INIT, EXIT_TIMEOUT]);
export const ACQUIRE_RETRY_DELAYS_MS = Object.freeze([30_000, 120_000]);

/**
 * Kills a worker and every process it started (e.g. the Chromium it launched),
 * and nothing else. Windows: `taskkill /T /F` on the worker's own PID tree.
 * POSIX: the worker is spawned detached as a process-group leader, so the group
 * is signalled. `deps` is injectable for tests.
 */
export function killTree(
  pid,
  { platform = process.platform, run = execFile, signal = process.kill } = {},
) {
  if (!Number.isInteger(pid) || pid <= 0) return Promise.resolve(false);
  if (platform === "win32") {
    return new Promise((resolve) => {
      run("taskkill", ["/PID", String(pid), "/T", "/F"], { windowsHide: true }, (err) =>
        resolve(!err),
      );
    });
  }
  try {
    signal(-pid, "SIGKILL");
    return Promise.resolve(true);
  } catch {
    try {
      signal(pid, "SIGKILL");
      return Promise.resolve(true);
    } catch {
      return Promise.resolve(false);
    }
  }
}

/**
 * Runs `attempt()` (resolving to an exit code) and retries transient codes after
 * each delay in `delays`. Returns { code, attempts, exhausted }: `exhausted` means
 * the last attempt was still transient, i.e. a persistent systemic failure.
 */
export async function comRetentativas(
  attempt,
  {
    delays = ACQUIRE_RETRY_DELAYS_MS,
    isTransient = (c) => TRANSIENT_EXIT_CODES.includes(c),
    sleep = (ms) => new Promise((r) => setTimeout(r, ms)),
    shouldStop = () => false,
    onRetry = () => {},
  } = {},
) {
  let code = await attempt();
  let attempts = 1;
  for (const delay of delays) {
    if (!isTransient(code) || shouldStop()) break;
    onRetry({ code, attempt: attempts, delay });
    await sleep(delay);
    if (shouldStop()) break;
    code = await attempt();
    attempts += 1;
  }
  return { code, attempts, exhausted: isTransient(code) };
}
