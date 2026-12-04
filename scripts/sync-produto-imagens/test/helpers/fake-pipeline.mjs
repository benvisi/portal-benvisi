// Stand-in for pipeline.mjs in orchestrator tests: records what it was given.
import fs from "node:fs";

const arg = (name) => process.argv.find((a) => a.startsWith(`--${name}=`))?.slice(name.length + 3);
const resumoFile = arg("resumo-json");
if (process.env.FAKE_MODE === "hang") setInterval(() => {}, 1000);
else {
  fs.writeFileSync(
    resumoFile,
    JSON.stringify({
      resultado: "sucesso",
      codigoParada: "meta_atingida",
      etapas: {},
      eco: {
        argv: process.argv.slice(2),
        deadline: process.env.WORKER_DEADLINE_EPOCH_MS,
        cwd: process.cwd(),
      },
    }),
  );
  console.log("fake pipeline ok — acentuação: avaliação");
}
