// Test fixture: a worker that starts a long-lived child (like acquire.mjs leaving
// Chromium open), records the child's PID, and never exits on its own.
import { spawn } from "node:child_process";
import fs from "node:fs";

const neto = spawn(process.execPath, ["-e", "setInterval(() => {}, 1000)"], { stdio: "ignore" });
fs.writeFileSync(process.argv[2], String(neto.pid));
setInterval(() => {}, 1000);
