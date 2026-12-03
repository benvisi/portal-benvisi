// Daily cap of automatic approval under real parallel sessions.
import {
  afirmar,
  contar,
  criarCandidato,
  emParalelo,
  habilitarAuto,
  igual,
  semear,
  tentar,
  verificarInvariantes,
  NOTAS_AUTO,
} from "./lib.mjs";

const aprovar = (c, id) =>
  tentar(c, "select public.aprovar_candidato_imagem_automatico($1) as pub", [id]);

async function candidatos(su, execucaoId, n, produto) {
  const ids = [];
  for (let i = 1; i <= n; i += 1) {
    ids.push(
      await criarCandidato(su, execucaoId, {
        produto,
        cor: `C${String(i).padStart(2, "0")}`,
        notas: NOTAS_AUTO,
      }),
    );
  }
  return ids;
}

export const cenarios = [
  {
    nome: "12 parallel automatic approvals with cap 3 approve exactly 3",
    repeticoes: 5,
    async executar(banco) {
      const { su, execucaoId } = await semear(banco);
      await habilitarAuto(su, 3);
      const ids = await candidatos(su, execucaoId, 12, "TSTCAP1");
      const workers = await Promise.all(ids.map(() => banco.cliente("service_role")));
      const res = await emParalelo(ids.map((id, i) => () => aprovar(workers[i], id)));

      const n = contar(res);
      igual(n, { OK: 3, LIMITE_DIARIO_ATINGIDO: 9 }, "outcomes");
      const { rows } = await su.query(
        `select (select count(*)::int from public.produto_imagem_candidatos where aprovacao_automatica) as aprovados,
                (select count(*)::int from public.produto_imagem_publicacoes) as pubs,
                (select usadas_hoje from public.get_aprovacao_automatica_status()) as usadas`,
      );
      igual(rows[0], { aprovados: 3, pubs: 3, usadas: 3 }, "persisted state");
      await verificarInvariantes(su);
    },
  },
  {
    nome: "cap 1 with 20 parallel sessions never lets a second approval through",
    repeticoes: 5,
    async executar(banco) {
      const { su, execucaoId } = await semear(banco);
      await habilitarAuto(su, 1);
      const ids = await candidatos(su, execucaoId, 20, "TSTCAP2");
      const workers = await Promise.all(ids.map(() => banco.cliente("service_role")));
      const res = await emParalelo(ids.map((id, i) => () => aprovar(workers[i], id)));
      igual(contar(res), { OK: 1, LIMITE_DIARIO_ATINGIDO: 19 }, "outcomes");
      const { rows } = await su.query(
        "select count(*)::int as n from public.produto_imagem_candidatos where aprovacao_automatica",
      );
      igual(rows[0].n, 1, "automatic approvals persisted");
    },
  },
  {
    nome: "cap 0 approves nothing even when many sessions try at once",
    async executar(banco) {
      const { su, execucaoId } = await semear(banco);
      await habilitarAuto(su, 0);
      const ids = await candidatos(su, execucaoId, 6, "TSTCAP3");
      const workers = await Promise.all(ids.map(() => banco.cliente("service_role")));
      const res = await emParalelo(ids.map((id, i) => () => aprovar(workers[i], id)));
      igual(contar(res), { LIMITE_DIARIO_ATINGIDO: 6 }, "outcomes");
    },
  },
  {
    nome: "8 sessions approving the SAME candidate create exactly one publication and spend one unit of the cap",
    repeticoes: 5,
    async executar(banco) {
      const { su, execucaoId } = await semear(banco);
      await habilitarAuto(su, 5);
      const [id] = await candidatos(su, execucaoId, 1, "TSTCAP4");
      const workers = await Promise.all(
        Array.from({ length: 8 }, () => banco.cliente("service_role")),
      );
      const res = await emParalelo(workers.map((w) => () => aprovar(w, id)));

      afirmar(
        res.every((r) => r.ok),
        `every call is idempotent: ${JSON.stringify(contar(res))}`,
      );
      const pubs = new Set(res.map((r) => r.rows[0].pub));
      igual(pubs.size, 1, "every caller receives the same publication id");
      const { rows } = await su.query(
        `select (select count(*)::int from public.produto_imagem_publicacoes) as pubs,
                (select count(*)::int from public.produto_imagem_publicacao_arquivos) as arquivos,
                (select usadas_hoje from public.get_aprovacao_automatica_status()) as usadas`,
      );
      igual(rows[0], { pubs: 1, arquivos: 2, usadas: 1 }, "persisted state");
      await verificarInvariantes(su);
    },
  },
];
