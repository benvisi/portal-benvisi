// Operator CLI for the AI spending ledger (orcamento-ia.mjs). Makes no API call and no database
// access; it only reads or writes the machine-local ledger.
//
//   npm run orcamento                                   status (read-only)
//   npm run orcamento -- --inicializar --gasto-dia=USD --gasto-mes=USD --avaliacoes-dia=N
//                                                       one-time opening balances (never overwrites)
//   npm run orcamento -- --reconhecer-excesso           after reviewing an estimate overrun
//
// Exit codes: 0 ok, 1 ledger/configuration problem.

import path from "node:path";
import dotenv from "dotenv";
import { fileURLToPath } from "node:url";

import { BudgetError, createBudget } from "./orcamento-ia.mjs";

dotenv.config({ path: path.join(path.dirname(fileURLToPath(import.meta.url)), "..", ".env") });

const KNOWN = ["inicializar", "reconhecer-excesso", "gasto-dia", "gasto-mes", "avaliacoes-dia"];

export function parseOrcamentoArgs(argv) {
  const flags = {};
  for (const raw of argv) {
    if (!raw.startsWith("--")) throw new Error(`argumento inesperado: ${raw}`);
    const eq = raw.indexOf("=");
    const name = eq === -1 ? raw.slice(2) : raw.slice(2, eq);
    if (!KNOWN.includes(name)) throw new Error(`opção desconhecida: --${name}`);
    flags[name] = eq === -1 ? true : raw.slice(eq + 1);
  }
  const number = (name) => {
    const v = flags[name];
    if (v === undefined || v === true || !/^\d+(\.\d+)?$/.test(String(v)))
      throw new Error(`--${name}=<número com ponto decimal> é obrigatório com --inicializar`);
    return Number(v);
  };
  if (flags.inicializar && flags["reconhecer-excesso"])
    throw new Error("--inicializar e --reconhecer-excesso são mutuamente exclusivos");
  if (flags.inicializar) {
    if (flags.inicializar !== true) throw new Error("--inicializar não aceita valor");
    const dayAttempts = number("avaliacoes-dia");
    if (!Number.isInteger(dayAttempts)) throw new Error("--avaliacoes-dia deve ser inteiro");
    return {
      acao: "inicializar",
      dayUsd: number("gasto-dia"),
      monthUsd: number("gasto-mes"),
      dayAttempts,
    };
  }
  for (const k of ["gasto-dia", "gasto-mes", "avaliacoes-dia"])
    if (flags[k] !== undefined) throw new Error(`--${k} só vale com --inicializar`);
  return { acao: flags["reconhecer-excesso"] ? "reconhecer" : "status" };
}

async function main() {
  const args = parseOrcamentoArgs(process.argv.slice(2));
  const budget = createBudget();
  let out;
  if (args.acao === "inicializar") out = { inicializado: await budget.initialize(args) };
  else if (args.acao === "reconhecer") out = await budget.acknowledgeExcess();
  else out = await budget.status();
  console.log(JSON.stringify(out, null, 2));
}

if (process.argv[1]?.endsWith("orcamento.mjs"))
  main().catch((e) => {
    console.error(e instanceof BudgetError ? `[${e.causa}] ${e.message}` : `ERRO: ${e.message}`);
    process.exit(1);
  });
