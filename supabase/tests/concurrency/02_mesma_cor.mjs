// Concurrent operations on the same product/colour must not create conflicting publications.
import {
  afirmar,
  contar,
  criarCandidato,
  emParalelo,
  habilitarAuto,
  igual,
  marcarArquivosEnviados,
  semear,
  tentar,
  verificarInvariantes,
  NOTAS_AUTO,
} from "./lib.mjs";

const auto = (c, id) =>
  tentar(c, "select public.aprovar_candidato_imagem_automatico($1) as pub", [id]);
const humana = (c, token, id) =>
  tentar(c, "select public.aprovar_candidato_imagem($1, $2, 0, 2, null, false) as pub", [
    token,
    id,
  ]);
const rejeitar = (c, token, id) =>
  tentar(c, "select public.rejeitar_candidato_imagem($1, $2, 'sem qualidade')", [token, id]);
const ativar = (c, id) => tentar(c, "select public.ativar_publicacao_imagem($1)", [id]);

export const cenarios = [
  {
    nome: "automatic approval vs human rejection of the same candidate: exactly one decision wins",
    repeticoes: 8,
    async executar(banco) {
      const { su, execucaoId, gestor } = await semear(banco);
      await habilitarAuto(su, 5);
      const id = await criarCandidato(su, execucaoId, {
        produto: "TSTCOR1",
        cor: "A01",
        notas: NOTAS_AUTO,
      });
      const w = await banco.cliente("service_role");
      const h = await banco.cliente("anon");
      const [a, r] = await emParalelo([() => auto(w, id), () => rejeitar(h, gestor.token, id)]);

      afirmar(
        a.ok !== r.ok,
        `exactly one of approve/reject succeeds: ${JSON.stringify([a.erro, r.erro])}`,
      );
      const { rows } = await su.query(
        `select c.status, c.aprovacao_automatica, (select count(*)::int from public.produto_imagem_publicacoes) as pubs
           from public.produto_imagem_candidatos c where c.id = $1`,
        [id],
      );
      if (a.ok)
        igual(rows[0], { status: "aprovado", aprovacao_automatica: true, pubs: 1 }, "approval won");
      else
        igual(
          rows[0],
          { status: "rejeitado", aprovacao_automatica: false, pubs: 0 },
          "rejection won",
        );
      await verificarInvariantes(su);
    },
  },
  {
    nome: "automatic vs human approval of the same candidate produce exactly one publication",
    repeticoes: 8,
    async executar(banco) {
      const { su, execucaoId, gestor } = await semear(banco);
      await habilitarAuto(su, 5);
      const id = await criarCandidato(su, execucaoId, {
        produto: "TSTCOR2",
        cor: "A01",
        notas: NOTAS_AUTO,
      });
      const w = await banco.cliente("service_role");
      const h = await banco.cliente("anon");
      const [a, hu] = await emParalelo([() => auto(w, id), () => humana(h, gestor.token, id)]);

      afirmar(
        a.ok !== hu.ok,
        `exactly one approval succeeds: ${JSON.stringify([a.erro, hu.erro])}`,
      );
      const { rows } = await su.query(
        "select count(*)::int as n from public.produto_imagem_publicacoes",
      );
      igual(rows[0].n, 1, "publications");
      await verificarInvariantes(su);
    },
  },
  {
    nome: "two reviewers approving the SAME candidate at once: one publication, one clean refusal",
    repeticoes: 8,
    async executar(banco) {
      const { su, execucaoId, gestor } = await semear(banco);
      const c1 = await criarCandidato(su, execucaoId, {
        produto: "TSTCOR3",
        cor: "A01",
        notas: NOTAS_AUTO,
      });
      const h1 = await banco.cliente("anon");
      const h2 = await banco.cliente("anon");
      const res = await emParalelo([
        () => humana(h1, gestor.token, c1),
        () => humana(h2, gestor.token, c1),
      ]);

      igual(contar(res), { OK: 1, TRANSICAO_INVALIDA: 1 }, "outcomes");
      const { rows } = await su.query(
        "select count(*)::int as n from public.produto_imagem_publicacoes",
      );
      igual(rows[0].n, 1, "publications");
      await verificarInvariantes(su);
    },
  },
  {
    nome: "approving a candidate while the worker inserts the next one for that colour keeps one pending candidate",
    repeticoes: 8,
    async executar(banco) {
      const { su, execucaoId, gestor } = await semear(banco);
      const c1 = await criarCandidato(su, execucaoId, {
        produto: "TSTCOR6",
        cor: "A01",
        notas: NOTAS_AUTO,
      });
      const h = await banco.cliente("anon");
      const w = await banco.cliente();
      const inserir = () =>
        criarCandidato(w, execucaoId, { produto: "TSTCOR6", cor: "A01", notas: NOTAS_AUTO }).then(
          () => ({ ok: true }),
          (e) => ({ ok: false, erro: e.message }),
        );
      const [ap, ins] = await emParalelo([() => humana(h, gestor.token, c1), inserir]);

      afirmar(ap.ok, `approval succeeds: ${ap.erro}`);
      // The insert either waited for the decision and succeeded, or hit the one-pending-per-colour index.
      afirmar(
        ins.ok || /produto_imagem_candidatos_pendente_uidx/.test(ins.erro),
        `unexpected insert outcome: ${ins.erro}`,
      );
      const { rows } = await su.query(
        "select count(*)::int as n from public.produto_imagem_candidatos where status = 'pendente'",
      );
      afirmar(rows[0].n <= 1, `pending candidates for one colour: ${rows[0].n}`);
      if (ins.ok) {
        const novo = await su.query(
          "select exige_aprovacao_humana as h from public.produto_imagem_candidatos where status = 'pendente'",
        );
        igual(novo.rows, [{ h: true }], "the next candidate of a colour always needs a human");
      }
      await verificarInvariantes(su);
    },
  },
  {
    nome: "6 workers activating the same publication leave exactly one active publication",
    repeticoes: 5,
    async executar(banco) {
      const { su, execucaoId, gestor } = await semear(banco);
      const id = await criarCandidato(su, execucaoId, {
        produto: "TSTCOR4",
        cor: "A01",
        notas: NOTAS_AUTO,
      });
      const h = await banco.cliente("anon");
      const pub = (await humana(h, gestor.token, id)).rows[0].pub;
      await marcarArquivosEnviados(su, pub);
      const ws = await Promise.all(Array.from({ length: 6 }, () => banco.cliente("service_role")));
      const res = await emParalelo(ws.map((w) => () => ativar(w, pub)));

      afirmar(
        res.every((r) => r.ok),
        `activation is idempotent: ${JSON.stringify(contar(res))}`,
      );
      const { rows } = await su.query("select status from public.produto_imagem_publicacoes");
      igual(rows, [{ status: "ativa" }], "publication");
      await verificarInvariantes(su);
    },
  },
  {
    nome: "replacing an active publication while it is being revoked never leaves two active ones",
    repeticoes: 8,
    async executar(banco) {
      const { su, execucaoId, gestor, admin } = await semear(banco);
      const c1 = await criarCandidato(su, execucaoId, {
        produto: "TSTCOR5",
        cor: "A01",
        notas: NOTAS_AUTO,
      });
      const h = await banco.cliente("anon");
      const pub1 = (await humana(h, gestor.token, c1)).rows[0].pub;
      await marcarArquivosEnviados(su, pub1);
      const w0 = await banco.cliente("service_role");
      afirmar((await ativar(w0, pub1)).ok, "first publication activates");

      // Administrator correction opens a new candidate for the same colour; a reviewer approves it.
      const corr = await tentar(
        h,
        "select public.corrigir_selecao_imagem($1, $2, 'trocar imagens') as id",
        [admin.token, c1],
      );
      afirmar(corr.ok, `correction opened: ${corr.erro}`);
      const c2 = corr.rows[0].id;
      // Revoking pub1 is refused while pub2 would be pending for the colour? Approve pub2 first.
      const pub2 = (await humana(h, gestor.token, c2)).rows[0].pub;
      await marcarArquivosEnviados(su, pub2);

      const a = await banco.cliente("anon");
      const w1 = await banco.cliente("service_role");
      const w2 = await banco.cliente("service_role");
      const res = await emParalelo([
        () => ativar(w1, pub2),
        () => ativar(w2, pub2),
        () =>
          tentar(a, "select public.revogar_publicacao_imagem($1, $2, 'imagem errada')", [
            admin.token,
            pub1,
          ]),
      ]);
      afirmar(
        res[0].ok && res[1].ok,
        `new publication activates: ${JSON.stringify(res.map((r) => r.erro))}`,
      );
      const { rows } = await su.query(
        "select count(*)::int as n from public.produto_imagem_publicacoes where status = 'ativa'",
      );
      igual(rows[0].n, 1, "active publications");
      await verificarInvariantes(su);
    },
  },
];
