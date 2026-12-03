// Disabling automatic approval: automatic publications are held, human-approved ones are not.
import {
  afirmar,
  contar,
  criarCandidato,
  emParalelo,
  esperarBloqueio,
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
const ativar = (c, id) => tentar(c, "select public.ativar_publicacao_imagem($1)", [id]);
const listar = async (c) =>
  (
    await c.query("select publicacao_id from public.listar_publicacoes_imagem_pendentes(20)")
  ).rows.map((r) => r.publicacao_id);

/** One automatic and one human-approved publication, both pending with every file uploaded. */
async function duasPublicacoes(banco) {
  const base = await semear(banco);
  const { su, execucaoId, gestor } = base;
  await habilitarAuto(su, 5);
  const ca = await criarCandidato(su, execucaoId, {
    produto: "TSTKIL1",
    cor: "AUT",
    notas: NOTAS_AUTO,
  });
  const ch = await criarCandidato(su, execucaoId, {
    produto: "TSTKIL1",
    cor: "HUM",
    notas: NOTAS_AUTO,
  });
  const w = await banco.cliente("service_role");
  const h = await banco.cliente("anon");
  const pubAuto = (await auto(w, ca)).rows[0].pub;
  const pubHumana = (
    await tentar(h, "select public.aprovar_candidato_imagem($1, $2, 0, 2, null, false) as pub", [
      gestor.token,
      ch,
    ])
  ).rows[0].pub;
  await marcarArquivosEnviados(su, pubAuto);
  await marcarArquivosEnviados(su, pubHumana);
  return { ...base, pubAuto, pubHumana, w };
}

export const cenarios = [
  {
    nome: "disabled: the worker queue lists and activates only the human-approved publication; re-enabling releases the automatic one",
    repeticoes: 3,
    async executar(banco) {
      const { su, pubAuto, pubHumana, w } = await duasPublicacoes(banco);
      igual((await listar(w)).sort(), [pubAuto, pubHumana].sort(), "both listed while enabled");

      await su.query(
        "update public.produto_imagem_aprovacao_automatica_config set habilitada = false",
      );
      igual(await listar(w), [pubHumana], "only the human publication is listed while disabled");

      const ws = await Promise.all(Array.from({ length: 6 }, () => banco.cliente("service_role")));
      const res = await emParalelo([
        ...ws.slice(0, 3).map((c) => () => ativar(c, pubAuto)),
        ...ws.slice(3).map((c) => () => ativar(c, pubHumana)),
      ]);
      igual(
        contar(res.slice(0, 3)),
        { APROVACAO_AUTOMATICA_DESATIVADA: 3 },
        "automatic publication is refused",
      );
      afirmar(
        res.slice(3).every((r) => r.ok),
        "human publication activates",
      );
      const { rows } = await su.query(
        "select id, status from public.produto_imagem_publicacoes order by status",
      );
      const st = Object.fromEntries(rows.map((r) => [r.id, r.status]));
      igual(st[pubAuto], "pendente", "automatic publication is held, not lost");
      igual(st[pubHumana], "ativa", "human publication is active");

      await su.query(
        "update public.produto_imagem_aprovacao_automatica_config set habilitada = true",
      );
      igual(await listar(w), [pubAuto], "released after re-enabling");
      afirmar((await ativar(w, pubAuto)).ok, "automatic publication activates once enabled again");
      await verificarInvariantes(su);
    },
  },
  {
    nome: "disable committing while an automatic approval waits on the config row: the approval is refused",
    repeticoes: 3,
    async executar(banco) {
      const { su, execucaoId } = await semear(banco);
      await habilitarAuto(su, 5);
      const id = await criarCandidato(su, execucaoId, {
        produto: "TSTKIL2",
        cor: "A01",
        notas: NOTAS_AUTO,
      });
      const desativa = await banco.cliente();
      const w = await banco.cliente("service_role");
      await desativa.query("begin");
      await desativa.query(
        "update public.produto_imagem_aprovacao_automatica_config set habilitada = false",
      );
      const pendente = auto(w, id);
      await esperarBloqueio(su, w.processID);
      await desativa.query("commit");
      const r = await pendente;
      igual(
        r.erro,
        "APROVACAO_AUTOMATICA_DESATIVADA",
        "approval started before the commit is refused after it",
      );
      const { rows } = await su.query(
        "select status, (select count(*)::int from public.produto_imagem_publicacoes) as pubs from public.produto_imagem_candidatos where id = $1",
        [id],
      );
      igual(rows[0], { status: "pendente", pubs: 0 }, "nothing was approved or queued");
    },
  },
  {
    nome: "an automatic approval in flight finishes before a disable takes effect (no half-queued publication)",
    repeticoes: 3,
    async executar(banco) {
      const { su, execucaoId } = await semear(banco);
      await habilitarAuto(su, 5);
      const id = await criarCandidato(su, execucaoId, {
        produto: "TSTKIL3",
        cor: "A01",
        notas: NOTAS_AUTO,
      });
      const aprova = await banco.cliente("service_role");
      const desativa = await banco.cliente();
      await aprova.query("begin");
      const ok = await aprova.query(
        "select public.aprovar_candidato_imagem_automatico($1) as pub",
        [id],
      );
      const pendente = desativa.query(
        "update public.produto_imagem_aprovacao_automatica_config set habilitada = false",
      );
      await esperarBloqueio(su, desativa.processID);
      await aprova.query("commit");
      await pendente;
      afirmar(ok.rows[0].pub, "approval returned a publication id");
      const { rows } = await su.query(
        "select (select status from public.produto_imagem_publicacoes) as pub, (select count(*)::int from public.produto_imagem_publicacao_arquivos) as arquivos",
      );
      igual(
        rows[0],
        { pub: "pendente", arquivos: 2 },
        "the publication was queued complete, then held by the disable",
      );
      const w = await banco.cliente("service_role");
      igual(await listar(w), [], "held while disabled");
    },
  },
  {
    nome: "toggling the switch while 10 automatic approvals and 3 human publications run leaves a consistent queue",
    repeticoes: 3,
    async executar(banco) {
      const { su, execucaoId, gestor } = await semear(banco);
      await habilitarAuto(su, 50);
      const autos = [];
      for (let i = 0; i < 10; i += 1) {
        autos.push(
          await criarCandidato(su, execucaoId, {
            produto: "TSTKIL4",
            cor: `A${String(i).padStart(2, "0")}`,
            notas: NOTAS_AUTO,
          }),
        );
      }
      const humanos = [];
      const h = await banco.cliente("anon");
      for (let i = 0; i < 3; i += 1) {
        const c = await criarCandidato(su, execucaoId, {
          produto: "TSTKIL4",
          cor: `H${i}`,
          notas: NOTAS_AUTO,
        });
        const pub = (
          await tentar(
            h,
            "select public.aprovar_candidato_imagem($1, $2, 0, 2, null, false) as pub",
            [gestor.token, c],
          )
        ).rows[0].pub;
        await marcarArquivosEnviados(su, pub);
        humanos.push(pub);
      }
      const ws = await Promise.all(autos.map(() => banco.cliente("service_role")));
      const wh = await Promise.all(humanos.map(() => banco.cliente("service_role")));
      const t1 = await banco.cliente();
      const res = await emParalelo([
        ...autos.map((id, i) => () => auto(ws[i], id)),
        ...humanos.map((p, i) => () => ativar(wh[i], p)),
        () =>
          tentar(
            t1,
            "update public.produto_imagem_aprovacao_automatica_config set habilitada = false",
          ),
      ]);
      const humanasOk = res.slice(10, 13);
      afirmar(
        humanasOk.every((r) => r.ok),
        "human publications activate regardless of the switch",
      );
      afirmar(
        res.slice(0, 10).every((r) => r.ok || r.erro === "APROVACAO_AUTOMATICA_DESATIVADA"),
        `unexpected automatic outcome: ${JSON.stringify(contar(res.slice(0, 10)))}`,
      );
      // Every automatic publication that was created is held (never active) now that the switch is off.
      const { rows } = await su.query(
        `select count(*)::int as n from public.produto_imagem_publicacoes p
           join public.produto_imagem_candidatos c on c.id = p.candidato_id
          where c.aprovacao_automatica and p.status <> 'pendente'`,
      );
      igual(rows[0].n, 0, "automatic publications that are not held");
      await verificarInvariantes(su);
    },
  },
];
