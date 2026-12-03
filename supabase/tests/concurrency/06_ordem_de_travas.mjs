// Mixed workload to catch lock-ordering deadlocks: global cap lock + colour locks
// (automatic approval), colour locks (worker insert trigger, cancellation, requests).
import {
  afirmar,
  criarCandidato,
  emParalelo,
  habilitarAuto,
  semear,
  tentar,
  verificarInvariantes,
  NOTAS_AUTO,
} from "./lib.mjs";

export const cenarios = [
  {
    nome: "automatic approvals, cancellations, requests and worker inserts across colours never deadlock",
    repeticoes: 5,
    async executar(banco) {
      const { su, execucaoId, gestor, admin } = await semear(banco);
      await habilitarAuto(su, 100);
      const h = await banco.cliente("anon");
      const n = 8;
      const autos = [];
      const cancelamentos = [];
      const insercoes = [];
      const pedidos = [];
      for (let i = 0; i < n; i += 1) {
        autos.push(
          await criarCandidato(su, execucaoId, {
            produto: "TSTORD",
            cor: `AU${i}`,
            notas: NOTAS_AUTO,
          }),
        );
        // Colour with an open request (to cancel while the worker fulfils it).
        const c = await criarCandidato(su, execucaoId, {
          produto: "TSTORD",
          cor: `RQ${i}`,
          notas: NOTAS_AUTO,
        });
        await h.query("select public.rejeitar_candidato_imagem($1, $2, 'ruim')", [gestor.token, c]);
        const ev = await h.query(
          "select public.solicitar_reaquisicao_imagem($1, $2, 'refazer') as id",
          [admin.token, c],
        );
        cancelamentos.push(ev.rows[0].id);
        insercoes.push(`RQ${i}`);
        // Colour whose rejected candidate gets a fresh request while the worker inserts.
        const d = await criarCandidato(su, execucaoId, {
          produto: "TSTORD",
          cor: `NW${i}`,
          notas: NOTAS_AUTO,
        });
        await h.query("select public.rejeitar_candidato_imagem($1, $2, 'ruim')", [gestor.token, d]);
        pedidos.push(d);
      }
      const clientes = async (qtd, papel) =>
        Promise.all(Array.from({ length: qtd }, () => banco.cliente(papel)));
      const wa = await clientes(n, "service_role");
      const ca = await clientes(n, "anon");
      const wi = await clientes(n, undefined);
      const pa = await clientes(n, "anon");
      const wn = await clientes(n, undefined);

      const ins = (c, cor) =>
        criarCandidato(c, execucaoId, { produto: "TSTORD", cor }).then(
          () => ({ ok: true, insercao: true }),
          (e) => ({ ok: false, insercao: true, erro: e.message }),
        );
      const res = await emParalelo([
        ...autos.map(
          (id, i) => () =>
            tentar(wa[i], "select public.aprovar_candidato_imagem_automatico($1)", [id]),
        ),
        ...cancelamentos.map(
          (ev, i) => () =>
            tentar(ca[i], "select public.cancelar_reaquisicao_imagem($1, $2, 'ja resolvido')", [
              admin.token,
              ev,
            ]),
        ),
        ...insercoes.map((cor, i) => () => ins(wi[i], cor)),
        ...pedidos.map(
          (id, i) => () =>
            tentar(pa[i], "select public.solicitar_reaquisicao_imagem($1, $2, 'refazer')", [
              admin.token,
              id,
            ]),
        ),
        ...pedidos.map((_, i) => () => ins(wn[i], `NW${i}`)),
      ]);
      const deadlocks = res.filter((r) => !r.ok && /deadlock/i.test(r.erro ?? ""));
      afirmar(deadlocks.length === 0, `deadlock detected: ${deadlocks[0]?.erro}`);
      // Acquisition inserts never fail.
      const falhasInsert = res.filter((r) => r.insercao && !r.ok);
      afirmar(falhasInsert.length === 0, `worker insert failed: ${falhasInsert[0]?.erro}`);
      await verificarInvariantes(su);
    },
  },
];
