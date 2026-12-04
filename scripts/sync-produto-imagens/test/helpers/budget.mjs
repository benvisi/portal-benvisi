// Test helper: an initialized AI budget ledger in a temporary directory.
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

import { createBudget } from "../../src/orcamento-ia.mjs";

export const NOON_BASE = Date.parse("2026-12-04T20:00:00Z"); // 16:00 in Manaus, budget day 2026-12-04

export async function initializedBudget({
  env = {},
  now = () => NOON_BASE,
  opening = { dayUsd: 0, monthUsd: 0, dayAttempts: 0 },
  lockWaitMs = 2000,
} = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "orcamento-"));
  const fullEnv = { AI_BUDGET_DIR: dir, ...env };
  const budget = createBudget({ env: fullEnv, now, lockWaitMs });
  await budget.initialize(opening);
  return { budget, dir, env: fullEnv, ledgerFile: path.join(dir, "ledger.jsonl") };
}

export const readEvents = (ledgerFile) =>
  fs
    .readFileSync(ledgerFile, "utf8")
    .split("\n")
    .filter(Boolean)
    .map((l) => JSON.parse(l));
