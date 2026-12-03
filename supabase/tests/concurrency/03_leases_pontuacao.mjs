// Scoring leases: no duplicate paid attempts, and stale results never overwrite newer ones.
import {
  afirmar,
  contar,
  criarCandidato,
  emParalelo,
  igual,
  notasRotuladas,
  semear,
  tentar,
  URL_PRINCIPAL,
  URL_SECUNDARIA,
} from "./lib.mjs";

const iniciar = (c, id) =>
  tentar(c, "select tentativa, tentativa_id from public.iniciar_tentativa_pontuacao($1)", [id]);
const encerrar = (c, id, t, resultado) =>
  tentar(c, "select public.encerrar_tentativa_pontuacao($1, $2, $3, 'erro sintetico')", [
    id,
    t,
    resultado,
  ]);
const registrar = (c, id, rotulo) =>
  tentar(c, "select public.registrar_pontuacao_candidato($1, $2, $3, $4, $5, $6::jsonb, '{}')", [
    id,
    URL_PRINCIPAL,
    `principal ${rotulo}`,
    URL_SECUNDARIA,
    `secundaria ${rotulo}`,
    JSON.stringify(notasRotuladas(rotulo)),
  ]);

const estado = async (su, id) =>
  (
    await su.query(
      `select pontuacao_tentativas as tentativas, pontuacao_tentativa_id is not null as aberta,
              scoring_notes is not null as pontuado, primary_candidate_reason as motivo,
              scoring_notes -> 'policy' -> 'advisories' ->> 0 as rotulo
         from public.produto_imagem_candidatos where id = $1`,
      [id],
    )
  ).rows[0];

const expirar = (su, id) =>
  su.query(
    "update public.produto_imagem_candidatos set pontuacao_tentativa_expira_em = now() - interval '1 minute' where id = $1",
    [id],
  );

export const cenarios = [
  {
    nome: "10 workers reserving a scoring attempt: one paid attempt, nine refused while it is open",
    repeticoes: 8,
    async executar(banco) {
      const { su, execucaoId } = await semear(banco);
      const id = await criarCandidato(su, execucaoId, { produto: "TSTLSE1", cor: "A01" });
      const ws = await Promise.all(Array.from({ length: 10 }, () => banco.cliente("service_role")));
      const res = await emParalelo(ws.map((w) => () => iniciar(w, id)));
      igual(contar(res), { OK: 1, PONTUACAO_EM_ANDAMENTO: 9 }, "outcomes");
      const e = await estado(su, id);
      igual({ t: e.tentativas, aberta: e.aberta }, { t: 1, aberta: true }, "counter and lease");
    },
  },
  {
    nome: "after the lease expires, parallel workers spend exactly one more attempt",
    repeticoes: 5,
    async executar(banco) {
      const { su, execucaoId } = await semear(banco);
      const id = await criarCandidato(su, execucaoId, { produto: "TSTLSE2", cor: "A01" });
      const w0 = await banco.cliente("service_role");
      afirmar((await iniciar(w0, id)).ok, "first attempt");
      await expirar(su, id);
      const ws = await Promise.all(Array.from({ length: 6 }, () => banco.cliente("service_role")));
      const res = await emParalelo(ws.map((w) => () => iniciar(w, id)));
      igual(contar(res), { OK: 1, PONTUACAO_EM_ANDAMENTO: 5 }, "outcomes");
      igual((await estado(su, id)).tentativas, 2, "attempts counted");
    },
  },
  {
    nome: "bursts across repeated expiries never exceed 3 paid attempts",
    repeticoes: 3,
    async executar(banco) {
      const { su, execucaoId } = await semear(banco);
      const id = await criarCandidato(su, execucaoId, { produto: "TSTLSE3", cor: "A01" });
      const ws = await Promise.all(Array.from({ length: 8 }, () => banco.cliente("service_role")));
      let aprovadas = 0;
      for (let rodada = 0; rodada < 5; rodada += 1) {
        const res = await emParalelo(ws.map((w) => () => iniciar(w, id)));
        aprovadas += res.filter((r) => r.ok).length;
        await expirar(su, id);
      }
      igual(aprovadas, 3, "attempts granted in total");
      const e = await estado(su, id);
      igual(e.tentativas, 3, "counter");
      const fim = await iniciar(ws[0], id);
      igual(fim.erro, "TENTATIVAS_PONTUACAO_ESGOTADAS", "exhausted");
    },
  },
  {
    nome: "closing the same attempt twice at once refunds a systemic failure only once",
    repeticoes: 8,
    async executar(banco) {
      const { su, execucaoId } = await semear(banco);
      const id = await criarCandidato(su, execucaoId, { produto: "TSTLSE4", cor: "A01" });
      const w0 = await banco.cliente("service_role");
      const t = (await iniciar(w0, id)).rows[0].tentativa_id;
      const ws = await Promise.all(Array.from({ length: 4 }, () => banco.cliente("service_role")));
      const res = await emParalelo(ws.map((w) => () => encerrar(w, id, t, "falha_sistemica")));
      igual(contar(res), { OK: 1, TENTATIVA_NAO_ABERTA: 3 }, "outcomes");
      const e = await estado(su, id);
      igual(
        { t: e.tentativas, aberta: e.aberta },
        { t: 0, aberta: false },
        "refunded exactly once",
      );
    },
  },
  {
    nome: "a candidate scored while workers race to reserve it is never reserved again",
    repeticoes: 8,
    async executar(banco) {
      const { su, execucaoId } = await semear(banco);
      const id = await criarCandidato(su, execucaoId, { produto: "TSTLSE5", cor: "A01" });
      const w0 = await banco.cliente("service_role");
      afirmar((await iniciar(w0, id)).ok, "attempt");
      const wr = await banco.cliente("service_role");
      const ws = await Promise.all(Array.from({ length: 5 }, () => banco.cliente("service_role")));
      const [reg, ...outros] = await emParalelo([
        () => registrar(wr, id, "A"),
        ...ws.map((w) => () => iniciar(w, id)),
      ]);
      afirmar(reg.ok, `score registered: ${reg.erro}`);
      afirmar(
        outros.every((r) => !r.ok && ["PONTUACAO_EM_ANDAMENTO", "JA_PONTUADO"].includes(r.erro)),
        `no extra attempt: ${JSON.stringify(contar(outros))}`,
      );
      const e = await estado(su, id);
      igual(
        { pontuado: e.pontuado, aberta: e.aberta, t: e.tentativas },
        { pontuado: true, aberta: false, t: 0 },
        "final",
      );
    },
  },
  {
    nome: "two results registered at once leave one coherent result (notes and reasons from the same writer)",
    repeticoes: 8,
    async executar(banco) {
      const { su, execucaoId } = await semear(banco);
      const id = await criarCandidato(su, execucaoId, { produto: "TSTLSE6", cor: "A01" });
      const wa = await banco.cliente("service_role");
      const wb = await banco.cliente("service_role");
      const res = await emParalelo([() => registrar(wa, id, "A"), () => registrar(wb, id, "B")]);
      afirmar(
        res.every((r) => r.ok),
        "both registrations succeed",
      );
      const e = await estado(su, id);
      igual(e.motivo, `principal ${e.rotulo}`, "reasons and notes come from the same result");
    },
  },
  {
    nome: "a stale result (expired lease, newer attempt already scored) must not overwrite the newer result",
    defeitoConhecido:
      "registrar_pontuacao_candidato ignores the lease id and an existing scoring_notes",
    repeticoes: 3,
    async executar(banco) {
      const { su, execucaoId } = await semear(banco);
      const id = await criarCandidato(su, execucaoId, { produto: "TSTLSE7", cor: "A01" });
      const a = await banco.cliente("service_role");
      const b = await banco.cliente("service_role");
      afirmar((await iniciar(a, id)).ok, "worker A reserves attempt 1");
      await expirar(su, id); // worker A stalls past the 15-minute lease
      afirmar((await iniciar(b, id)).ok, "worker B reserves attempt 2");
      afirmar((await registrar(b, id, "NOVO")).ok, "worker B registers its result");
      const atrasado = await registrar(a, id, "ANTIGO"); // worker A finally returns
      const e = await estado(su, id);
      igual(
        e.rotulo,
        "NOVO",
        `stale result overwrote the newer one (late registration ${atrasado.ok ? "accepted" : `refused: ${atrasado.erro}`})`,
      );
    },
  },
];
