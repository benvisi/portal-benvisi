// Child process for the cross-process ledger tests. Reads its setup from the environment:
//   AI_BUDGET_DIR + limits, TEST_NOW (ms), TEST_COUNT, TEST_MODE = reserve | settle | die
import { createBudget } from "../../src/orcamento-ia.mjs";

const budget = createBudget({
  env: process.env,
  now: () => Number(process.env.TEST_NOW),
  lockWaitMs: 30_000,
});
const count = Number(process.env.TEST_COUNT ?? 1);
const mode = process.env.TEST_MODE ?? "reserve";
let ok = 0;
const refused = {};
for (let i = 0; i < count; i += 1) {
  try {
    const r = await budget.reserve({
      model: "claude-sonnet-5-5",
      textBytes: 4500,
      images: [{ width: 768, height: 768 }],
      maxTokens: 4250,
      key: `child-${process.pid}-${i}`,
    });
    ok += 1;
    if (mode === "die") process.exit(0); // killed between the reservation and the response
    if (mode === "settle") await budget.settle(r, { input_tokens: 3500, output_tokens: 1000 });
  } catch (e) {
    refused[e.causa ?? "erro"] = (refused[e.causa ?? "erro"] ?? 0) + 1;
  }
}
console.log(JSON.stringify({ ok, refused }));
