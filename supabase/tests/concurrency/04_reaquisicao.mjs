// Reacquisition requests, cancellation and the acquisition worker racing each other.
import {
  afirmar,
  contar,
  criarCandidato,
  emParalelo,
  esperarBloqueio,
  igual,
  semear,
  tentar,
  verificarInvariantes,
  NOTAS_AUTO,
} from "./lib.mjs";

const solicitar = (c, token, id) =>
  tentar(c, "select public.solicitar_reaquisicao_imagem($1, $2, 'fotos antigas') as id", [
    token,
    id,
  ]);
const cancelar = (c, token, evento) =>
  tentar(c, "select public.cancelar_reaquisicao_imagem($1, $2, 'ja resolvido') as id", [
    token,
    evento,
  ]);

/** A colour whose latest candidate was rejected by a reviewer, ready for a reacquisition request. */
async function corRejeitada(banco, produto) {
  const base = await semear(banco);
  const c1 = await criarCandidato(base.su, base.execucaoId, {
    produto,
    cor: "A01",
    notas: NOTAS_AUTO,
  });
  const h = await banco.cliente("anon");
  const r = await tentar(h, "select public.rejeitar_candidato_imagem($1, $2, 'fotos ruins')", [
    base.gestor.token,
    c1,
  ]);
  afirmar(r.ok, `fixture rejection: ${r.erro}`);
  return { ...base, c1, h };
}

async function eventosDe(su, acao) {
  return (
    await su.query("select id from public.produto_imagem_eventos_admin where acao = $1", [acao])
  ).rows;
}

export const cenarios = [
  {
    nome: "6 administrators requesting a reacquisition at once create exactly one request",
    repeticoes: 8,
    async executar(banco) {
      const { su, admin, c1 } = await corRejeitada(banco, "TSTREA1");
      const cs = await Promise.all(Array.from({ length: 6 }, () => banco.cliente("anon")));
      const res = await emParalelo(cs.map((c) => () => solicitar(c, admin.token, c1)));
      igual(contar(res), { OK: 1, REAQUISICAO_PENDENTE: 5 }, "outcomes");
      igual((await eventosDe(su, "reaquisicao")).length, 1, "request events");
      await verificarInvariantes(su);
    },
  },
  {
    nome: "6 administrators cancelling the same request at once record exactly one cancellation",
    repeticoes: 8,
    async executar(banco) {
      const { su, admin, c1, h } = await corRejeitada(banco, "TSTREA2");
      const evento = (await solicitar(h, admin.token, c1)).rows[0].id;
      const cs = await Promise.all(Array.from({ length: 6 }, () => banco.cliente("anon")));
      const res = await emParalelo(cs.map((c) => () => cancelar(c, admin.token, evento)));
      igual(contar(res), { OK: 1, REAQUISICAO_NAO_PENDENTE: 5 }, "outcomes");
      igual((await eventosDe(su, "cancelamento_reaquisicao")).length, 1, "cancellation events");
      await verificarInvariantes(su);
    },
  },
  {
    nome: "cancelling while a second administrator re-requests leaves at most one open request",
    repeticoes: 8,
    async executar(banco) {
      const { su, admin, c1, h } = await corRejeitada(banco, "TSTREA3");
      const evento = (await solicitar(h, admin.token, c1)).rows[0].id;
      const a = await banco.cliente("anon");
      const b = await banco.cliente("anon");
      await emParalelo([
        () => cancelar(a, admin.token, evento),
        () => solicitar(b, admin.token, c1),
      ]);
      const abertas = (
        await su.query(
          "select count(*)::int as n from public.produto_imagem_eventos_admin e where e.acao = 'reaquisicao' and public.produto_imagem_reaquisicao_pendente(e.produto, e.cor_codigo) = e.id",
        )
      ).rows[0].n;
      afirmar(abertas <= 1, `open requests for the colour: ${abertas}`);
      await verificarInvariantes(su);
    },
  },
  {
    nome: "requesting a reacquisition vs reserving a scoring attempt on a pending candidate: never both",
    repeticoes: 8,
    async executar(banco) {
      const { su, execucaoId, admin } = await semear(banco);
      const id = await criarCandidato(su, execucaoId, { produto: "TSTREA4", cor: "A01" });
      const h = await banco.cliente("anon");
      const w = await banco.cliente("service_role");
      const [sol, ini] = await emParalelo([
        () => solicitar(h, admin.token, id),
        () => tentar(w, "select tentativa from public.iniciar_tentativa_pontuacao($1)", [id]),
      ]);
      // Whichever ran first wins: the request is refused while the lease is open
      // (PONTUACAO_EM_ANDAMENTO) or the reservation is refused once the candidate is closed.
      afirmar(!(sol.ok && ini.ok), `both succeeded: ${JSON.stringify([sol.erro, ini.erro])}`);
      const { rows } = await su.query(
        "select status, pontuacao_tentativa_id is not null as aberta from public.produto_imagem_candidatos where id = $1",
        [id],
      );
      afirmar(
        !(rows[0].status === "rejeitado" && rows[0].aberta),
        "a rejected candidate must not keep an open lease",
      );
      await verificarInvariantes(su);
    },
  },
  {
    nome: "two acquisition workers fulfilling the same request: only one candidate carries the request",
    repeticoes: 5,
    async executar(banco) {
      const { su, execucaoId, admin, c1, h } = await corRejeitada(banco, "TSTREA5");
      const evento = (await solicitar(h, admin.token, c1)).rows[0].id;
      const w1 = await banco.cliente();
      const w2 = await banco.cliente();
      const ins = (c) =>
        criarCandidato(c, execucaoId, { produto: "TSTREA5", cor: "A01" }).then(
          () => ({ ok: true }),
          (e) => ({ ok: false, erro: e.message }),
        );
      await emParalelo([() => ins(w1), () => ins(w2)]);
      const { rows } = await su.query(
        "select count(*)::int as n from public.produto_imagem_candidatos where evento_origem_id = $1",
        [evento],
      );
      igual(rows[0].n, 1, "candidates fulfilling the request");
      await verificarInvariantes(su);
    },
  },
  {
    nome: "cancellation waits for the worker's uncommitted candidate that is linked to the request, then is refused",
    repeticoes: 3,
    async executar(banco) {
      const { su, execucaoId, admin, c1, h } = await corRejeitada(banco, "TSTREA6");
      const evento = (await solicitar(h, admin.token, c1)).rows[0].id;
      const worker = await banco.cliente();
      const canceladora = await banco.cliente("anon");

      // Worker transaction: the trigger links the new candidate to the open request
      // and keeps the colour lock until commit.
      await worker.query("begin");
      await criarCandidato(worker, execucaoId, { produto: "TSTREA6", cor: "A01" });
      const cancelamento = cancelar(canceladora, admin.token, evento);
      await esperarBloqueio(su, canceladora.processID);
      await worker.query("commit");

      igual((await cancelamento).erro, "REAQUISICAO_NAO_PENDENTE", "cancellation after fulfilment");
      igual(
        (await eventosDe(su, "cancelamento_reaquisicao")).length,
        0,
        "no cancellation recorded",
      );
      const { rows } = await su.query(
        "select origem from public.produto_imagem_candidatos where evento_origem_id = $1",
        [evento],
      );
      igual(rows, [{ origem: "reaquisicao" }], "the request was fulfilled");
      await verificarInvariantes(su);
    },
  },
  {
    nome: "the worker's insert waits for an uncommitted cancellation, then is a plain acquisition",
    repeticoes: 3,
    async executar(banco) {
      const { su, execucaoId, admin, c1, h } = await corRejeitada(banco, "TSTREA9");
      const evento = (await solicitar(h, admin.token, c1)).rows[0].id;
      const canceladora = await banco.cliente("anon");
      const worker = await banco.cliente();

      await canceladora.query("begin");
      const c = await cancelar(canceladora, admin.token, evento);
      afirmar(c.ok, `cancel inside the transaction: ${c.erro}`);
      const insercao = criarCandidato(worker, execucaoId, { produto: "TSTREA9", cor: "A01" });
      await esperarBloqueio(su, worker.processID);
      await canceladora.query("commit");
      await insercao;

      const { rows } = await su.query(
        "select origem, evento_origem_id is null as sem_evento from public.produto_imagem_candidatos order by criado_em desc limit 1",
      );
      igual(
        rows[0],
        { origem: "aquisicao", sem_evento: true },
        "candidate after a cancelled request",
      );
      await verificarInvariantes(su);
    },
  },
  {
    nome: "cancellation and the worker's insert fired together: the request is cancelled XOR fulfilled",
    repeticoes: 25,
    async executar(banco) {
      const { su, execucaoId, admin, c1, h } = await corRejeitada(banco, "TSTREA10");
      const evento = (await solicitar(h, admin.token, c1)).rows[0].id;
      const canceladora = await banco.cliente("anon");
      const worker = await banco.cliente();
      const [canc, ins] = await emParalelo([
        () => cancelar(canceladora, admin.token, evento),
        () =>
          criarCandidato(worker, execucaoId, { produto: "TSTREA10", cor: "A01" }).then(
            () => ({ ok: true }),
            (e) => ({ ok: false, erro: e.message }),
          ),
      ]);
      afirmar(ins.ok, `the acquisition insert never fails: ${ins.erro}`);
      const { rows } = await su.query(
        "select count(*)::int as n from public.produto_imagem_candidatos where evento_origem_id = $1",
        [evento],
      );
      afirmar(
        canc.ok ? rows[0].n === 0 : canc.erro === "REAQUISICAO_NAO_PENDENTE" && rows[0].n === 1,
        `cancel=${canc.ok ? "OK" : canc.erro}, candidates linked to the request=${rows[0].n}`,
      );
      await verificarInvariantes(su);
    },
  },
  {
    nome: "cancellation committed first: the worker's later candidate is a plain acquisition, not tied to the request",
    async executar(banco) {
      const { su, execucaoId, admin, c1, h } = await corRejeitada(banco, "TSTREA7");
      const evento = (await solicitar(h, admin.token, c1)).rows[0].id;
      const a = await banco.cliente("anon");
      afirmar((await cancelar(a, admin.token, evento)).ok, "cancelled");
      const w = await banco.cliente();
      await criarCandidato(w, execucaoId, { produto: "TSTREA7", cor: "A01" });
      const { rows } = await su.query(
        "select origem, evento_origem_id is null as sem_evento, exige_aprovacao_humana as humana from public.produto_imagem_candidatos order by criado_em desc limit 1",
      );
      igual(rows[0], { origem: "aquisicao", sem_evento: true, humana: true }, "later candidate");
      await verificarInvariantes(su);
    },
  },
  {
    nome: "cancellation and the worker's insert both queued behind a held colour lock: the request is cancelled XOR fulfilled",
    repeticoes: 5,
    async executar(banco) {
      const { su, execucaoId, admin, c1, h } = await corRejeitada(banco, "TSTREA8");
      const evento = (await solicitar(h, admin.token, c1)).rows[0].id;
      // Another administrator action holds the colour lock inside a transaction.
      const segura = await banco.cliente();
      await segura.query("begin");
      await segura.query("select public.produto_imagem_lock('TSTREA8', 'A01')");
      const canc = await banco.cliente("anon");
      const worker = await banco.cliente();
      const cancelamento = cancelar(canc, admin.token, evento);
      await esperarBloqueio(su, canc.processID);
      const insercao = criarCandidato(worker, execucaoId, { produto: "TSTREA8", cor: "A01" }).then(
        () => ({ ok: true }),
        (e) => ({ ok: false, erro: e.message }),
      );
      await esperarBloqueio(su, worker.processID); // the insert queues on the same lock (trigger)
      await segura.query("commit");
      const [c, ins] = await Promise.all([cancelamento, insercao]);

      afirmar(ins.ok, `the acquisition insert never fails: ${ins.erro}`);
      const { rows } = await su.query(
        "select count(*)::int as n from public.produto_imagem_candidatos where evento_origem_id = $1",
        [evento],
      );
      afirmar(
        c.ok ? rows[0].n === 0 : c.erro === "REAQUISICAO_NAO_PENDENTE" && rows[0].n === 1,
        `cancel=${c.ok ? "OK" : c.erro}, candidates linked to the request=${rows[0].n}`,
      );
      await verificarInvariantes(su);
    },
  },
];
