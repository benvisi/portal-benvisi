import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

import { SessionInitError, launchSession } from "../src/lacoste.mjs";
import {
  ACQUIRE_RETRY_DELAYS_MS,
  EXIT_SESSION_INIT,
  EXIT_TIMEOUT,
  comRetentativas,
  killTree,
} from "../src/processos.mjs";
import { runWorker } from "../src/lote.mjs";
import {
  MAX_SCORE_ATTEMPTS,
  filtrarEsgotados,
  loadScoreAttempts,
  registrarTentativasScore,
} from "../src/lote-selecao.mjs";

const here = path.dirname(fileURLToPath(import.meta.url));

function fakeBrowser(goto) {
  const b = {
    closed: 0,
    close: async () => {
      b.closed += 1;
    },
    newContext: async () => ({ newPage: async () => ({ goto }) }),
  };
  return b;
}

test("launchSession closes Chromium when homepage navigation fails", async () => {
  const browser = fakeBrowser(async () => {
    throw new Error("net::ERR_SSL_PROTOCOL_ERROR");
  });
  await assert.rejects(launchSession({ launch: async () => browser }), (e) => {
    assert.ok(e instanceof SessionInitError);
    assert.match(e.message, /ERR_SSL_PROTOCOL_ERROR/);
    return true;
  });
  assert.equal(browser.closed, 1);
});

test("launchSession is bounded: a hung start times out and closes Chromium", async () => {
  const browser = fakeBrowser(() => new Promise(() => {}));
  await assert.rejects(
    launchSession({ launch: async () => browser, timeoutMs: 50 }),
    /session init failed: session init exceeded 50 ms/,
  );
  assert.equal(browser.closed, 1);
});

test("launchSession closes a browser whose launch finishes after the timeout", async () => {
  const browser = fakeBrowser(async () => {});
  const late = new Promise((r) => setTimeout(() => r(browser), 100));
  await assert.rejects(launchSession({ launch: () => late, timeoutMs: 20 }), SessionInitError);
  await new Promise((r) => setTimeout(r, 150));
  assert.equal(browser.closed, 1);
});

test("killTree targets only the worker's own process tree", async () => {
  const calls = [];
  const run = (cmd, args, opts, cb) => {
    calls.push([cmd, args]);
    cb(null);
  };
  assert.equal(await killTree(4321, { platform: "win32", run }), true);
  assert.deepEqual(calls, [["taskkill", ["/PID", "4321", "/T", "/F"]]]);

  const signals = [];
  await killTree(4321, { platform: "linux", signal: (pid, sig) => signals.push([pid, sig]) });
  assert.deepEqual(signals, [[-4321, "SIGKILL"]]); // process group, not every node/chrome

  assert.equal(await killTree(undefined, { platform: "win32", run }), false);
  assert.equal(calls.length, 1);
});

test("runWorker timeout kills the worker and the child it started", async () => {
  const pidFile = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "lote-")), "neto.pid");
  const code = await runWorker(path.join(here, "fixtures", "worker-pendurado.mjs"), [pidFile], {
    timeoutMs: 1500,
  });
  assert.equal(code, EXIT_TIMEOUT);
  const neto = Number(fs.readFileSync(pidFile, "utf8"));
  let alive = true;
  for (let i = 0; i < 20 && alive; i++) {
    try {
      process.kill(neto, 0);
      await new Promise((r) => setTimeout(r, 100));
    } catch {
      alive = false;
    }
  }
  assert.equal(alive, false, "grandchild process survived the timeout");
});

test("acquisition retries: transient failures back off, then exhaust and stop", async () => {
  const sleeps = [];
  const sleep = async (ms) => sleeps.push(ms);
  let n = 0;
  const always = await comRetentativas(async () => (n++, EXIT_SESSION_INIT), { sleep });
  assert.deepEqual(always, { code: EXIT_SESSION_INIT, attempts: 3, exhausted: true });
  assert.deepEqual(sleeps, [...ACQUIRE_RETRY_DELAYS_MS]);
  assert.equal(n, 3);

  const codes = [EXIT_TIMEOUT, 0];
  const recovers = await comRetentativas(async () => codes.shift(), { sleep: async () => {} });
  assert.deepEqual(recovers, { code: 0, attempts: 2, exhausted: false });

  // Non-transient failures are not retried (existing per-chunk handling applies).
  let calls = 0;
  const other = await comRetentativas(async () => (calls++, 1), { sleep: async () => {} });
  assert.deepEqual(other, { code: 1, attempts: 1, exhausted: false });
  assert.equal(calls, 1);

  // An interrupt stops further retries.
  const stopped = await comRetentativas(async () => EXIT_SESSION_INIT, {
    sleep: async () => {},
    shouldStop: () => true,
  });
  assert.equal(stopped.attempts, 1);
});

test("scoring retry limit is durable across runs and cleared on success", () => {
  const file = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "lote-")), "tentativas.json");
  const a = { produto: "P1", cor_codigo: "01" };
  const b = { produto: "P2", cor_codigo: "02" };
  for (let i = 0; i < MAX_SCORE_ATTEMPTS; i++) registrarTentativasScore(file, { failed: [a] });
  registrarTentativasScore(file, { failed: [b] });
  const r = filtrarEsgotados([a, b], loadScoreAttempts(file));
  assert.deepEqual(r.exhausted, [a]);
  assert.deepEqual(r.allowed, [b]);
  registrarTentativasScore(file, { scored: [b] });
  assert.deepEqual(loadScoreAttempts(file), { "P1:01": MAX_SCORE_ATTEMPTS });
});
