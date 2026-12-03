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
const registrar = (c, id, rotulo, tentativaId) =>
  tentar(
    c,
    "select public.registrar_pontuacao_candidato($1, $2, $3, $4, $5, $6, $7::jsonb, '{}')",
    [
      id,
      tentativaId,
      URL_PRINCIPAL,
      `principal ${rotulo}`,
      URL_SECUNDARIA,
      `secundaria ${rotulo}`,
      JSON.stringify(notasRotuladas(rotulo)),
    ],
  );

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
      const tentativa = await iniciar(w0, id);
      afirmar(tentativa.ok, "attempt");
      const wr = await banco.cliente("service_role");
      const ws = await Promise.all(Array.from({ length: 5 }, () => banco.cliente("service_role")));
      const [reg, ...outros] = await emParalelo([
        () => registrar(wr, id, "A", tentativa.rows[0].tentativa_id),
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
    nome: "two workers registering with the SAME attempt at once: one accepted, one refused, result coherent",
    repeticoes: 8,
    async executar(banco) {
      const { su, execucaoId } = await semear(banco);
      const id = await criarCandidato(su, execucaoId, { produto: "TSTLSE6", cor: "A01" });
      const w0 = await banco.cliente("service_role");
      const t = (await iniciar(w0, id)).rows[0].tentativa_id;
      const wa = await banco.cliente("service_role");
      const wb = await banco.cliente("service_role");
      const res = await emParalelo([
        () => registrar(wa, id, "A", t),
        () => registrar(wb, id, "B", t),
      ]);
      igual(contar(res), { OK: 1, JA_PONTUADO: 1 }, "outcomes");
      const e = await estado(su, id);
      igual(e.motivo, `principal ${e.rotulo}`, "reasons and notes come from the same result");
      igual(
        { aberta: e.aberta, t: e.tentativas },
        { aberta: false, t: 0 },
        "lease released, counter reset",
      );
    },
  },
  {
    nome: "a stale result (expired lease, newer attempt already scored) never overwrites the newer result",
    repeticoes: 3,
    async executar(banco) {
      const { su, execucaoId } = await semear(banco);
      const id = await criarCandidato(su, execucaoId, { produto: "TSTLSE7", cor: "A01" });
      const a = await banco.cliente("service_role");
      const b = await banco.cliente("service_role");
      const ta = (await iniciar(a, id)).rows[0].tentativa_id;
      await expirar(su, id); // worker A stalls past the 15-minute lease
      const tb = (await iniciar(b, id)).rows[0].tentativa_id;
      afirmar((await registrar(b, id, "NOVO", tb)).ok, "worker B registers its result");
      const antes = await estado(su, id);
      const atrasado = await registrar(a, id, "ANTIGO", ta); // worker A finally returns
      afirmar(!atrasado.ok, "the stale result is refused");
      igual(atrasado.erro, "JA_PONTUADO", "refusal");
      igual(await estado(su, id), antes, "accepted result untouched");
      igual(antes.rotulo, "NOVO", "newer result kept");
    },
  },
  {
    nome: "a superseded attempt is refused while the newer attempt is still open, and the newer one then succeeds",
    repeticoes: 3,
    async executar(banco) {
      const { su, execucaoId } = await semear(banco);
      const id = await criarCandidato(su, execucaoId, { produto: "TSTLSE8", cor: "A01" });
      const a = await banco.cliente("service_role");
      const b = await banco.cliente("service_role");
      const ta = (await iniciar(a, id)).rows[0].tentativa_id;
      await expirar(su, id);
      const tb = (await iniciar(b, id)).rows[0].tentativa_id;
      const antes = await estado(su, id);
      const atrasado = await registrar(a, id, "ANTIGO", ta);
      igual(atrasado.erro, "TENTATIVA_NAO_ABERTA", "superseded attempt");
      igual(await estado(su, id), antes, "nothing changed by the refused call");
      // The superseded worker closes its (already replaced) attempt: refused, nothing refunded twice.
      igual(
        (await encerrar(a, id, ta, "falha_sistemica")).erro,
        "TENTATIVA_NAO_ABERTA",
        "stale close",
      );
      igual(await estado(su, id), antes, "stale close changed nothing");
      afirmar((await registrar(b, id, "NOVO", tb)).ok, "current attempt registers");
      igual((await estado(su, id)).rotulo, "NOVO", "result");
    },
  },
  {
    nome: "the current attempt is refused once its lease expired; the paid attempt stays counted",
    repeticoes: 3,
    async executar(banco) {
      const { su, execucaoId } = await semear(banco);
      const id = await criarCandidato(su, execucaoId, { produto: "TSTLSE9", cor: "A01" });
      const a = await banco.cliente("service_role");
      const t = (await iniciar(a, id)).rows[0].tentativa_id;
      await expirar(su, id);
      const antes = await estado(su, id);
      igual((await registrar(a, id, "TARDE", t)).erro, "TENTATIVA_NAO_ABERTA", "expired lease");
      igual(await estado(su, id), antes, "nothing changed");
      igual(
        antes,
        { ...antes, tentativas: 1, pontuado: false },
        "attempt still counted, still unscored",
      );
      // The worker closes it as an ordinary failure (still allowed: the id is still the open one).
      afirmar((await encerrar(a, id, t, "falha")).ok, "close after expiry keeps working");
      igual((await estado(su, id)).tentativas, 1, "failure stays counted");
    },
  },
  {
    nome: "missing, unknown and completed attempt ids are refused; the legacy 7-argument RPC no longer exists",
    async executar(banco) {
      const { su, execucaoId } = await semear(banco);
      const id = await criarCandidato(su, execucaoId, { produto: "TSTLSE10", cor: "A01" });
      const a = await banco.cliente("service_role");
      const t = (await iniciar(a, id)).rows[0].tentativa_id;
      const antes = await estado(su, id);
      igual((await registrar(a, id, "X", null)).erro, "TENTATIVA_NAO_ABERTA", "null attempt id");
      igual(
        (await registrar(a, id, "X", "00000000-0000-4000-8000-000000000000")).erro,
        "TENTATIVA_NAO_ABERTA",
        "unknown attempt id",
      );
      igual(await estado(su, id), antes, "nothing changed");
      afirmar((await registrar(a, id, "A", t)).ok, "valid attempt registers");
      const depois = await estado(su, id);
      igual((await registrar(a, id, "B", t)).erro, "JA_PONTUADO", "completed attempt");
      igual(await estado(su, id), depois, "accepted result untouched");

      const legado = await tentar(
        a,
        "select public.registrar_pontuacao_candidato($1, $2, $3, $4, $5, $6::jsonb, '{}'::text[])",
        [id, URL_PRINCIPAL, "r", URL_SECUNDARIA, "r", JSON.stringify(notasRotuladas("LEGADO"))],
      );
      afirmar(
        !legado.ok && /does not exist/.test(legado.erro),
        `legacy RPC must not exist: ${legado.erro}`,
      );
      const { rows } = await su.query(
        "select count(*)::int as n from pg_proc where proname = 'registrar_pontuacao_candidato'",
      );
      igual(rows[0].n, 1, "only the lease-aware overload exists");
    },
  },
];
