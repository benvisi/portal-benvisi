// Exception e-mails for the product-image pipeline (pure: no I/O here).
//
// Input is the pipeline summary (pipeline-core.mjs). Only problems a person
// has to fix produce an e-mail; successful runs, empty queues, limits, human
// review referrals, retryable failures and the automatic-approval switch
// being off never do. Repeats are deduplicated by incident key across runs
// (state file, see notificacoes-envio.mjs) and the number of e-mails per day
// is capped.

export const DESTINATARIO_PADRAO = "josh@benvisi.com.br";
export const REENVIO_HORAS = 24; // reminder while the same problem persists
export const MAX_EMAILS_POR_DIA = 6; // hard cap across all incidents
const DIA_MS = 24 * 60 * 60_000;

// Results after which every stage ran (or legitimately stopped), so an
// incident absent from the summary can be considered resolved.
const RESULTADOS_COMPLETOS = ["sucesso", "sucesso_sem_trabalho", "parcial"];

const TIPOS = {
  aquisicao: {
    titulo: "falha persistente na aquisição de imagens da Lacoste",
    problema: (r) =>
      `A aquisição no site da Lacoste falhou mesmo após as novas tentativas automáticas (${motivo(r)}).`,
    afetado: (r) =>
      `A execução parou antes da aprovação e da publicação. Adquiridos nesta execução: ${
        r.etapas?.aquisicao?.adquiridos ?? 0
      }. Os candidatos já pontuados continuam aguardando revisão humana.`,
    acao: "Verifique a internet e o servidor, abra o site da Lacoste no navegador do servidor e confira se há bloqueio ou mudança no site. A próxima execução retoma sozinha.",
  },
  anthropic: {
    titulo: "créditos ou autenticação da Anthropic",
    problema: (r) =>
      `A avaliação das imagens pela IA foi recusada por falta de créditos ou chave inválida (${motivo(r)}).`,
    afetado: (r) =>
      `Nenhuma nova avaliação será feita até a correção. Avaliações feitas antes da falha: ${
        r.etapas?.pontuacao?.pontuados ?? 0
      }. Os candidatos adquiridos ficam pendentes e são retomados na próxima execução (a tentativa não é descontada).`,
    acao: "Confira o saldo e a chave da API no console da Anthropic e, se necessário, recarregue os créditos ou atualize ANTHROPIC_API_KEY no .env do servidor.",
  },
  orcamento_ia: {
    titulo: "controle de gasto com IA indisponível",
    problema: (r) => {
      const a = (r.alertas ?? []).find((x) => x.codigo === "orcamento_ia_falha");
      return `A avaliação das imagens pela IA foi parada porque o controle de gasto não pôde ser usado com segurança (${a?.mensagem ?? "sem detalhe"}).`;
    },
    afetado: (r) =>
      `Nenhuma nova avaliação por IA foi feita nesta execução. A aprovação dos candidatos já pontuados e a publicação das imagens já aprovadas continuaram normalmente. Avaliações feitas antes da parada: ${
        r.etapas?.pontuacao?.pontuados ?? 0
      }.`,
    acao: "No servidor, rode `npm run orcamento` para ver o estado. Se o controle ainda não foi inicializado, siga o README (seção do orçamento de IA); se o ledger estiver ausente ou corrompido, restaure o backup da pasta C:\PortalBenvisi\state\orcamento-ia (ele nunca é recriado sozinho). Se o custo real passou da estimativa, revise e rode `npm run orcamento -- --reconhecer-excesso`.",
  },
  configuracao: {
    titulo: "configuração ou migração incompatível",
    problema: (r) => `O pipeline não pode rodar com a configuração atual (${motivo(r)}).`,
    afetado: () => "Nada foi adquirido, avaliado, aprovado ou publicado nesta execução.",
    acao: "Confira se as migrações 20261201_001, 20261201_002 e 20261201_003 foram aplicadas e se o .env do servidor está completo. Depois rode `npm run pipeline` (prévia, somente leitura) para confirmar.",
  },
  publicacao_esgotada: {
    titulo: "publicações com tentativas esgotadas",
    problema: (r, inc) =>
      `${inc.publicacoes.length} publicação(ões) falharam 5 vezes e saíram da fila automática.`,
    afetado: (r, inc) =>
      inc.publicacoes
        .slice(0, 10)
        .map(
          (p) =>
            `- ${p.produto}:${p.corCodigo} (${p.tentativas} tentativas; último erro: ${
              p.ultimoErro ?? "—"
            })`,
        )
        .join("\n") +
      (inc.publicacoes.length > 10 ? `\n- e mais ${inc.publicacoes.length - 10}` : ""),
    acao: "Corrija a causa do erro e recoloque a publicação na fila (reenfileirar_publicacao_imagem; consulta de diagnóstico no README do worker) ou revogue-a em Imagens de produto › Aprovações.",
  },
  erro: {
    titulo: "erro inesperado no pipeline",
    problema: (r) => `O pipeline terminou com um erro inesperado (${motivo(r)}).`,
    afetado: (r) =>
      `Etapas: aquisição ${r.etapas?.aquisicao?.estado ?? "—"}, aprovação ${
        r.etapas?.aprovacao?.estado ?? "—"
      }, publicação ${r.etapas?.publicacao?.estado ?? "—"}. O que já foi gravado continua válido.`,
    acao: "Veja o log e o resumo JSON abaixo. Se o erro se repetir, rode `npm run pipeline` (prévia) para diagnosticar.",
  },
};

function motivo(r) {
  const a = (r.alertas ?? []).find((x) => x.codigo === r.codigoParada) ?? (r.alertas ?? [])[0];
  return a?.mensagem ?? r.codigoParada ?? r.resultado ?? "sem detalhe";
}

/**
 * Incidents in a summary that need a person, each with a stable dedup key.
 * Returns [] for everything routine (also when precisaAtencao is false).
 */
export function classificarIncidentes(resumo) {
  if (!resumo?.precisaAtencao || resumo.modo === "previa") return [];
  const out = [];
  const parada = resumo.codigoParada;
  if (resumo.resultado === "falha_configuracao" || parada === "migracao_ausente")
    out.push({ tipo: "configuracao", chave: `configuracao:${parada ?? "desconhecido"}` });
  else if (parada === "falha_sistemica_aquisicao" || parada === "site_bloqueado")
    out.push({ tipo: "aquisicao", chave: "aquisicao:lacoste" });
  else if (parada === "creditos_anthropic")
    out.push({ tipo: "anthropic", chave: "anthropic:creditos_ou_autenticacao" });
  else if (parada === "orcamento_ia_falha") {
    // Reported below with the other budget alerts, whatever stopped the run last.
  } else if (resumo.resultado === "erro" || resumo.resultado === "falha_sistemica")
    out.push({ tipo: "erro", chave: `erro:${parada ?? "desconhecido"}` });

  // A ledger/configuration problem with the AI budget is operational (exhausting the budget is not).
  if ((resumo.alertas ?? []).some((a) => a.codigo === "orcamento_ia_falha"))
    out.push({ tipo: "orcamento_ia", chave: "orcamento_ia:falha" });

  const esgotadas = resumo.etapas?.publicacao?.esgotadas ?? [];
  if (esgotadas.length > 0)
    out.push({
      tipo: "publicacao_esgotada",
      // One key per publication: only newly exhausted ones trigger an e-mail.
      chave: `publicacao_esgotada:${esgotadas
        .map((p) => p.publicacaoId)
        .sort()
        .join(",")}`,
      publicacoes: esgotadas,
      ids: esgotadas.map((p) => p.publicacaoId),
    });
  return out;
}

export function estadoVazio() {
  return {
    versao: 1,
    incidentes: {},
    publicacoesNotificadas: {},
    publicacoesIncertas: {},
    envios: [],
  };
}

/**
 * Decides what to send now. Rules: a new incident is sent at once; the same
 * incident again only after REENVIO_HORAS (marked as a reminder); exhausted
 * publications are sent only for ids not yet notified (or whose last send had
 * an uncertain outcome, which is reminded after REENVIO_HORAS); at most
 * MAX_EMAILS_POR_DIA e-mails in any 24 h. Incidents not seen in a run that
 * completed are closed, so a later recurrence is "new" again.
 * Returns { enviar: incidents (empty = no e-mail), suprimidos, estado }.
 */
export function planejarEnvio(resumo, estadoAnterior, agoraMs, opts = {}) {
  const reenvioMs = (opts.reenvioHoras ?? REENVIO_HORAS) * 3_600_000;
  const maxDia = opts.maxPorDia ?? MAX_EMAILS_POR_DIA;
  const estado = structuredClone(estadoAnterior ?? estadoVazio());
  const agora = new Date(agoraMs).toISOString();
  estado.envios = (estado.envios ?? []).filter((t) => agoraMs - Date.parse(t) < DIA_MS);

  const incidentes = classificarIncidentes(resumo);
  const enviar = [];
  const suprimidos = [];

  for (const inc of incidentes) {
    if (inc.tipo === "publicacao_esgotada") {
      const incertas = estado.publicacoesIncertas ?? {};
      const novas = inc.publicacoes.filter((p) => {
        if (!estado.publicacoesNotificadas[p.publicacaoId]) return true;
        const incerta = incertas[p.publicacaoId];
        return incerta !== undefined && agoraMs - Date.parse(incerta) >= reenvioMs;
      });
      if (novas.length > 0)
        enviar.push({
          ...inc,
          publicacoes: novas,
          lembrete: novas.every((p) => estado.publicacoesNotificadas[p.publicacaoId]),
        });
      else suprimidos.push(inc.chave);
      continue;
    }
    const st = estado.incidentes[inc.chave];
    const ultimo = st?.ultimoEnvioEm ? Date.parse(st.ultimoEnvioEm) : null;
    estado.incidentes[inc.chave] = {
      tipo: inc.tipo,
      primeiraEm: st?.primeiraEm ?? agora,
      ultimaOcorrenciaEm: agora,
      ocorrencias: (st?.ocorrencias ?? 0) + 1,
      ultimoEnvioEm: st?.ultimoEnvioEm ?? null,
    };
    if (ultimo === null || agoraMs - ultimo >= reenvioMs)
      enviar.push({
        ...inc,
        lembrete: ultimo !== null,
        ocorrencias: estado.incidentes[inc.chave].ocorrencias,
      });
    else suprimidos.push(inc.chave);
  }

  // Resolution: only a run that went through its stages can close incidents.
  if (RESULTADOS_COMPLETOS.includes(resumo?.resultado)) {
    const ativos = new Set(incidentes.map((i) => i.chave));
    for (const chave of Object.keys(estado.incidentes))
      if (!ativos.has(chave)) delete estado.incidentes[chave];
  }
  const lista = resumo?.etapas?.publicacao?.esgotadas;
  if (
    Array.isArray(lista) &&
    resumo?.modo === "persist" &&
    RESULTADOS_COMPLETOS.includes(resumo?.resultado)
  ) {
    const atuais = new Set(lista.map((p) => p.publicacaoId));
    for (const id of Object.keys(estado.publicacoesNotificadas))
      if (!atuais.has(id)) delete estado.publicacoesNotificadas[id];
    for (const id of Object.keys(estado.publicacoesIncertas ?? {}))
      if (!atuais.has(id)) delete estado.publicacoesIncertas[id];
  }

  if (enviar.length > 0 && estado.envios.length >= maxDia) {
    estado.suprimidosPorLimite = (estado.suprimidosPorLimite ?? 0) + 1;
    return {
      enviar: [],
      suprimidos: [...suprimidos, ...enviar.map((i) => i.chave)],
      limiteDiario: true,
      estado,
    };
  }
  return { enviar, suprimidos, limiteDiario: false, estado };
}

/**
 * Marks a delivery in the state. A definitive failure is never recorded (the
 * next run retries). With `incerto` the send may have been processed: it is
 * recorded so it is not duplicated at once, but stays eligible for the 24 h
 * reminder (incidents through ultimoEnvioEm, exhausted publications through
 * publicacoesIncertas).
 */
export function registrarEnvio(estado, enviados, agoraMs, { incerto = false } = {}) {
  const novo = structuredClone(estado);
  const agora = new Date(agoraMs).toISOString();
  novo.envios = [...(novo.envios ?? []), agora];
  novo.suprimidosPorLimite = 0;
  for (const inc of enviados) {
    if (inc.tipo === "publicacao_esgotada") {
      novo.publicacoesIncertas ??= {};
      for (const p of inc.publicacoes) {
        novo.publicacoesNotificadas[p.publicacaoId] = agora;
        if (incerto) novo.publicacoesIncertas[p.publicacaoId] = agora;
        else delete novo.publicacoesIncertas[p.publicacaoId];
      }
    } else if (novo.incidentes[inc.chave]) {
      novo.incidentes[inc.chave].ultimoEnvioEm = agora;
    }
  }
  return novo;
}

// ---------------------------------------------------------------------------
// Redaction: no credential may reach an e-mail or a log line.
// ---------------------------------------------------------------------------
const PADROES_SEGREDO = [
  /sk-ant-[A-Za-z0-9_-]{8,}/g,
  /\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}/g, // JWT (Supabase keys)
  /\bsb_(secret|publishable)_[A-Za-z0-9_-]{8,}/g,
  /\bBearer\s+[A-Za-z0-9._~+/-]{8,}=*/gi,
  /\b((?:api[_-]?key|apikey|token|secret|password|senha|key)\s*[=:]\s*)[^\s&"',;]+/gi,
];
const NOME_SEGREDO = /(KEY|SECRET|TOKEN|PASSWORD|SENHA|PIN)/i;

export function ocultarSegredos(texto, env = process.env) {
  let s = String(texto ?? "");
  for (const [nome, valor] of Object.entries(env)) {
    if (!valor || valor.length < 8 || !NOME_SEGREDO.test(nome)) continue;
    s = s.split(valor).join("[oculto]");
  }
  for (const re of PADROES_SEGREDO)
    s = s.replace(re, (m, prefixo) =>
      typeof prefixo === "string" && /[=:]\s*$/.test(prefixo) ? `${prefixo}[oculto]` : "[oculto]",
    );
  return s;
}

/** Concise pt-BR e-mail for the incidents to send now. */
export function montarEmail(enviar, resumo, { para = DESTINATARIO_PADRAO, logs, env } = {}) {
  const principal = enviar[0];
  const tipo = TIPOS[principal.tipo];
  const lembrete = enviar.every((i) => i.lembrete);
  const assunto =
    `[Portal Benvisi] Imagens de produto: ${tipo.titulo}` +
    (enviar.length > 1 ? ` (+${enviar.length - 1})` : "") +
    (lembrete ? " — continua" : "");

  const blocos = enviar.map((inc) => {
    const t = TIPOS[inc.tipo];
    const repeticao = inc.lembrete
      ? inc.ocorrencias
        ? `\nContinua ocorrendo (${inc.ocorrencias} execuções desde o primeiro aviso).`
        : "\nContinua pendente (o aviso anterior não teve o envio confirmado)."
      : "";
    return [
      `■ ${t.titulo[0].toUpperCase()}${t.titulo.slice(1)}`,
      `Problema: ${t.problema(resumo, inc)}${repeticao}`,
      `Trabalho afetado:\n${t.afetado(resumo, inc)}`,
      `Ação recomendada: ${t.acao}`,
    ].join("\n");
  });

  const texto = [
    ...blocos,
    "",
    `Execução: ${resumo.execucaoId ?? "—"} — início ${resumo.inicio ?? "—"}, resultado ${
      resumo.resultado ?? "—"
    } (${resumo.codigoParada ?? "—"}).`,
    `Resumo da execução: ${logs?.resumo ?? "—"}`,
    `Logs do worker: ${logs?.pasta ?? "—"}`,
    "",
    `Enquanto o mesmo problema continuar, este aviso só se repete a cada ${REENVIO_HORAS} h.`,
  ].join("\n");

  return { para, assunto: ocultarSegredos(assunto, env), texto: ocultarSegredos(texto, env) };
}
