export interface Employee {
  funcionario_id: string;
  nome: string;
}

export interface VerifyPinSuccess {
  success: true;
  funcionario_id: string;
  /** Full/legal name (funcionarios.nome). */
  nome: string;
  /** Employee-facing informal identity (funcionarios.apelido), falls back to nome server-side. */
  apelido: string;
  cargo: string;
  error_code: null;
  session_token: string;
}

export interface VerifyPinFailure {
  success: false;
  funcionario_id: string | null;
  nome: string | null;
  apelido: string | null;
  cargo: string | null;
  error_code: "INVALID_INPUT" | "INVALID_CREDENTIALS";
  session_token: null;
}

export type VerifyPinResult = VerifyPinSuccess | VerifyPinFailure;

export function isEmployee(value: unknown): value is Employee {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  return (
    typeof candidate.funcionario_id === "string" &&
    candidate.funcionario_id.length > 0 &&
    typeof candidate.nome === "string"
  );
}

export function isVerifyPinSuccess(value: unknown): value is VerifyPinSuccess {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  return (
    candidate.success === true &&
    typeof candidate.funcionario_id === "string" &&
    candidate.funcionario_id.length > 0 &&
    typeof candidate.nome === "string" &&
    candidate.nome.length > 0 &&
    typeof candidate.apelido === "string" &&
    candidate.apelido.length > 0 &&
    typeof candidate.cargo === "string" &&
    candidate.cargo.length > 0 &&
    typeof candidate.session_token === "string" &&
    candidate.session_token.length > 0
  );
}

export type ListaVezStatus = "disponivel" | "em_atendimento" | "finalizando";

const LISTA_VEZ_STATUSES: readonly ListaVezStatus[] = [
  "disponivel",
  "em_atendimento",
  "finalizando",
];

export interface ListaVezEntry {
  id_funcionario: string;
  nome: string;
  status: ListaVezStatus;
  ordem: number | null;
  iniciado_em: string | null;
  id_atendimento: string | null;
  id_funcionario_iniciador: string | null;
  prazo_provisorio_em: string | null;
}

export function isListaVezEntry(value: unknown): value is ListaVezEntry {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  return (
    typeof candidate.id_funcionario === "string" &&
    candidate.id_funcionario.length > 0 &&
    typeof candidate.nome === "string" &&
    typeof candidate.status === "string" &&
    LISTA_VEZ_STATUSES.includes(candidate.status as ListaVezStatus) &&
    (candidate.ordem === null || typeof candidate.ordem === "number") &&
    (candidate.iniciado_em === null || typeof candidate.iniciado_em === "string") &&
    (candidate.id_atendimento === null || typeof candidate.id_atendimento === "string") &&
    (candidate.id_funcionario_iniciador === null ||
      typeof candidate.id_funcionario_iniciador === "string") &&
    (candidate.prazo_provisorio_em === null || typeof candidate.prazo_provisorio_em === "string")
  );
}

export type AtendimentoStatus = "ativo" | "finalizando" | "pendente_fechamento";

const ATENDIMENTO_STATUSES: readonly AtendimentoStatus[] = [
  "ativo",
  "finalizando",
  "pendente_fechamento",
];

export interface AtendimentoAtivo {
  id: string;
  status: AtendimentoStatus;
  iniciado_em: string;
  fora_de_ordem: boolean;
  prazo_provisorio_em: string;
  iniciado_por_nome: string | null;
  checklist_obrigatorio: boolean | null;
  // Milestone 2D: the Manaus calendar date (YYYY-MM-DD) this Atendimento
  // originally belonged to — only meaningful once status is
  // "pendente_fechamento" (drives the recovery screen's contextual date
  // copy); null for a same-day ativo/finalizando Atendimento.
  dia_negocio_original: string | null;
}

export function isAtendimentoAtivo(value: unknown): value is AtendimentoAtivo {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  return (
    typeof candidate.id === "string" &&
    candidate.id.length > 0 &&
    typeof candidate.status === "string" &&
    ATENDIMENTO_STATUSES.includes(candidate.status as AtendimentoStatus) &&
    typeof candidate.iniciado_em === "string" &&
    typeof candidate.fora_de_ordem === "boolean" &&
    typeof candidate.prazo_provisorio_em === "string" &&
    (candidate.iniciado_por_nome === null || typeof candidate.iniciado_por_nome === "string") &&
    (candidate.checklist_obrigatorio === null ||
      typeof candidate.checklist_obrigatorio === "boolean") &&
    (candidate.dia_negocio_original === null || typeof candidate.dia_negocio_original === "string")
  );
}

/**
 * iniciar_atendimento's own return shape — deliberately narrower than
 * AtendimentoAtivo. It never returned a status column (a freshly-started
 * Atendimento is always 'ativo' by construction, so there was never
 * anything to disambiguate), and Milestone 2A did not change that RPC's
 * signature. AtendimentoAtivo gained a required status field for
 * get_atendimento_ativo's newer shape; reusing that guard here caused a
 * confirmed bug — iniciar_atendimento's genuinely successful response was
 * rejected by isAtendimentoAtivo for lacking status, throwing client-side
 * after the server had already committed the new Atendimento, surfacing a
 * false "start failed" error while the backend state was actually correct.
 */
export interface AtendimentoIniciado {
  id: string;
  iniciado_em: string;
  fora_de_ordem: boolean;
  prazo_provisorio_em: string;
}

export function isAtendimentoIniciado(value: unknown): value is AtendimentoIniciado {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  return (
    typeof candidate.id === "string" &&
    candidate.id.length > 0 &&
    typeof candidate.iniciado_em === "string" &&
    typeof candidate.fora_de_ordem === "boolean" &&
    typeof candidate.prazo_provisorio_em === "string"
  );
}

export type MotivoCategoria = "convertido" | "nao_convertido";

const MOTIVO_CATEGORIAS: readonly MotivoCategoria[] = ["convertido", "nao_convertido"];

export interface AtendimentoMotivo {
  id: string;
  codigo: string;
  categoria: MotivoCategoria;
  rotulo: string;
  detalhe_obrigatorio: boolean;
  ordem_exibicao: number;
}

export function isAtendimentoMotivo(value: unknown): value is AtendimentoMotivo {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  return (
    typeof candidate.id === "string" &&
    candidate.id.length > 0 &&
    typeof candidate.codigo === "string" &&
    typeof candidate.categoria === "string" &&
    MOTIVO_CATEGORIAS.includes(candidate.categoria as MotivoCategoria) &&
    typeof candidate.rotulo === "string" &&
    typeof candidate.detalhe_obrigatorio === "boolean" &&
    typeof candidate.ordem_exibicao === "number"
  );
}

/**
 * get_atendimento_resumo_hoje (Card #36) — one row per (vendedor ativo,
 * atendimento concluído hoje, resultado de cliente). Flat/repeated-header
 * shape, same idiom as ContagemDetalheLinha/EscalaEntradaPeriodo: a vendedor
 * with zero concluded atendimentos today gets exactly one row with every
 * atendimento/outcome field null; an atendimento with N atendimento_clientes
 * outcomes repeats its own id/iniciado_em/concluido_em on N rows, one per
 * outcome. Ordered server-side by vendedor (apelido asc, never by
 * performance), then iniciado_em desc, then outcome insertion order — the
 * frontend aggregates this into both the "Por vendedor" and "Por
 * atendimento" views without a second RPC call (see
 * src/lib/atendimentoResumoHoje.ts).
 */
export interface AtendimentoResumoHojeLinha {
  funcionario_id: string;
  funcionario_nome: string;
  id_atendimento: string | null;
  iniciado_em: string | null;
  concluido_em: string | null;
  id_atendimento_cliente: string | null;
  categoria: MotivoCategoria | null;
  motivo_rotulo: string | null;
  detalhe: string | null;
}

export function isAtendimentoResumoHojeLinha(value: unknown): value is AtendimentoResumoHojeLinha {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  const optionalString = (v: unknown) => v === null || typeof v === "string";
  return (
    typeof candidate.funcionario_id === "string" &&
    candidate.funcionario_id.length > 0 &&
    typeof candidate.funcionario_nome === "string" &&
    optionalString(candidate.id_atendimento) &&
    optionalString(candidate.iniciado_em) &&
    optionalString(candidate.concluido_em) &&
    optionalString(candidate.id_atendimento_cliente) &&
    (candidate.categoria === null ||
      MOTIVO_CATEGORIAS.includes(candidate.categoria as MotivoCategoria)) &&
    optionalString(candidate.motivo_rotulo) &&
    optionalString(candidate.detalhe)
  );
}

export interface AtendimentoChecklistItem {
  id: string;
  versao: number;
  codigo: string;
  titulo: string;
  guia_bullets: string[] | null;
  ordem_exibicao: number;
  obrigatorio: boolean;
}

export function isAtendimentoChecklistItem(value: unknown): value is AtendimentoChecklistItem {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  return (
    typeof candidate.id === "string" &&
    candidate.id.length > 0 &&
    typeof candidate.versao === "number" &&
    typeof candidate.codigo === "string" &&
    candidate.codigo.length > 0 &&
    typeof candidate.titulo === "string" &&
    (candidate.guia_bullets === null ||
      (Array.isArray(candidate.guia_bullets) &&
        candidate.guia_bullets.every((bullet) => typeof bullet === "string"))) &&
    typeof candidate.ordem_exibicao === "number" &&
    typeof candidate.obrigatorio === "boolean"
  );
}

export type ChecklistPolicy = "required" | "defer_allowed" | "periodic_verification";

const CHECKLIST_POLICIES: readonly ChecklistPolicy[] = [
  "required",
  "defer_allowed",
  "periodic_verification",
];

export function isChecklistPolicy(value: unknown): value is ChecklistPolicy {
  return typeof value === "string" && CHECKLIST_POLICIES.includes(value as ChecklistPolicy);
}

// Milestone 4C.1: matches escala_classificar_turno's output plus the two
// non-shift statuses and the "missing data" fallback — see
// 20260825_003_add_escala_schema.sql / 20260825_004_add_escala_read_rpcs.sql.
// Milestone 4C.2 (browser QA): the dedicated "gestao" section was dropped —
// gerência employees are now classified into the normal shift buckets
// (20260826_002_bucket_gestao_into_normal_sections.sql). Their hours come
// back null from the RPC, so their rows render name-only.
// "feriado" is derived (never stored) for a registered holiday on which the
// store is closed, in a published month — see
// 20261130_001_escala_feriado_fechado_e_configuracao_dezembro_2026.sql.
export type EscalaSecao =
  "manha" | "intermediario" | "tarde" | "folga" | "ferias" | "feriado" | "a_confirmar";

const ESCALA_SECOES: readonly EscalaSecao[] = [
  "manha",
  "intermediario",
  "tarde",
  "folga",
  "ferias",
  "feriado",
  "a_confirmar",
];

export type FeriadoAbrangencia = "nacional" | "estadual" | "municipal";

const FERIADO_ABRANGENCIAS: readonly FeriadoAbrangencia[] = ["nacional", "estadual", "municipal"];

export interface EscalaEntradaPeriodo {
  data: string;
  id_funcionario: string;
  nome: string;
  apelido: string;
  secao: EscalaSecao;
  hora_inicio: string | null;
  hora_fim: string | null;
  feriado_nome: string | null;
  feriado_abrangencia: FeriadoAbrangencia | null;
}

export function isEscalaEntradaPeriodo(value: unknown): value is EscalaEntradaPeriodo {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  return (
    typeof candidate.data === "string" &&
    typeof candidate.id_funcionario === "string" &&
    candidate.id_funcionario.length > 0 &&
    typeof candidate.nome === "string" &&
    typeof candidate.apelido === "string" &&
    typeof candidate.secao === "string" &&
    ESCALA_SECOES.includes(candidate.secao as EscalaSecao) &&
    (candidate.hora_inicio === null || typeof candidate.hora_inicio === "string") &&
    (candidate.hora_fim === null || typeof candidate.hora_fim === "string") &&
    (candidate.feriado_nome === null || typeof candidate.feriado_nome === "string") &&
    (candidate.feriado_abrangencia === null ||
      (typeof candidate.feriado_abrangencia === "string" &&
        FERIADO_ABRANGENCIAS.includes(candidate.feriado_abrangencia as FeriadoAbrangencia)))
  );
}

export interface EscalaEntradaMes {
  data: string;
  secao: EscalaSecao;
  hora_inicio: string | null;
  hora_fim: string | null;
  feriado_nome: string | null;
  feriado_abrangencia: FeriadoAbrangencia | null;
}

export function isEscalaEntradaMes(value: unknown): value is EscalaEntradaMes {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  return (
    typeof candidate.data === "string" &&
    typeof candidate.secao === "string" &&
    ESCALA_SECOES.includes(candidate.secao as EscalaSecao) &&
    (candidate.hora_inicio === null || typeof candidate.hora_inicio === "string") &&
    (candidate.hora_fim === null || typeof candidate.hora_fim === "string") &&
    (candidate.feriado_nome === null || typeof candidate.feriado_nome === "string") &&
    (candidate.feriado_abrangencia === null ||
      (typeof candidate.feriado_abrangencia === "string" &&
        FERIADO_ABRANGENCIAS.includes(candidate.feriado_abrangencia as FeriadoAbrangencia)))
  );
}

export interface EscalaMesPublicado {
  mes_referencia: string;
  publicado_em: string;
}

export function isEscalaMesPublicado(value: unknown): value is EscalaMesPublicado {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  return typeof candidate.mes_referencia === "string" && typeof candidate.publicado_em === "string";
}

// =============================================================================
// Milestone 4D — Contagem de Embalagens V1. Matches the RPCs in
// 20260827_001_add_contagem_embalagens.sql. All numeric totals are returned
// by Postgres as `bigint`/`int` casts, which PostgREST serializes as JSON
// numbers — hence `number`, not `string`, in the guards below.
// =============================================================================

export type ContagemStatus = "pendente_revisao" | "revisada";

const CONTAGEM_STATUSES: readonly ContagemStatus[] = ["pendente_revisao", "revisada"];

export interface ContagemCatalogoItem {
  id: string;
  familia: string;
  tamanho: string;
  rotulo: string;
  unidades_por_pacote: number;
  ordem_exibicao: number;
}

export function isContagemCatalogoItem(value: unknown): value is ContagemCatalogoItem {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  return (
    typeof candidate.id === "string" &&
    candidate.id.length > 0 &&
    typeof candidate.familia === "string" &&
    typeof candidate.tamanho === "string" &&
    typeof candidate.rotulo === "string" &&
    candidate.rotulo.length > 0 &&
    typeof candidate.unidades_por_pacote === "number" &&
    candidate.unidades_por_pacote > 0 &&
    typeof candidate.ordem_exibicao === "number"
  );
}

// Milestone 4D.1 — draft resume. One row per get_or_start_contagem_ativa
// result: header columns repeated per saved item, id_item/pacotes_fechados/
// unidades_avulsas null on the lone row returned for a brand-new draft with
// nothing autosaved yet (see 20260912_001_add_contagem_draft_resume.sql).
export interface ContagemAtivaLinha {
  id_contagem: string;
  iniciado_por_nome: string;
  iniciado_em: string;
  id_item: string | null;
  pacotes_fechados: number | null;
  unidades_avulsas: number | null;
}

export function isContagemAtivaLinha(value: unknown): value is ContagemAtivaLinha {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  return (
    typeof candidate.id_contagem === "string" &&
    candidate.id_contagem.length > 0 &&
    typeof candidate.iniciado_por_nome === "string" &&
    typeof candidate.iniciado_em === "string" &&
    (candidate.id_item === null || typeof candidate.id_item === "string") &&
    (candidate.pacotes_fechados === null || typeof candidate.pacotes_fechados === "number") &&
    (candidate.unidades_avulsas === null || typeof candidate.unidades_avulsas === "number")
  );
}

export interface ContagemPendente {
  id: string;
  submetido_por_nome: string;
  submetido_em: string;
  observacao: string | null;
  total_itens: number;
}

export function isContagemPendente(value: unknown): value is ContagemPendente {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  return (
    typeof candidate.id === "string" &&
    candidate.id.length > 0 &&
    typeof candidate.submetido_por_nome === "string" &&
    typeof candidate.submetido_em === "string" &&
    (candidate.observacao === null || typeof candidate.observacao === "string") &&
    typeof candidate.total_itens === "number"
  );
}

export interface ContagemHistoricoRegistro {
  id: string;
  submetido_por_nome: string;
  submetido_em: string;
  observacao: string | null;
  revisada_por_nome: string | null;
  revisada_em: string | null;
  total_itens: number;
}

export function isContagemHistoricoRegistro(value: unknown): value is ContagemHistoricoRegistro {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  return (
    typeof candidate.id === "string" &&
    candidate.id.length > 0 &&
    typeof candidate.submetido_por_nome === "string" &&
    typeof candidate.submetido_em === "string" &&
    (candidate.observacao === null || typeof candidate.observacao === "string") &&
    (candidate.revisada_por_nome === null || typeof candidate.revisada_por_nome === "string") &&
    (candidate.revisada_em === null || typeof candidate.revisada_em === "string") &&
    typeof candidate.total_itens === "number"
  );
}

// get_contagem_detalhe returns one row per item, each carrying the
// submission-header columns (repeated) so the client renders header + table
// from one payload — same idiom as get_escala_periodo's feriado columns.
export interface ContagemDetalheLinha {
  id_contagem: string;
  submetido_por_nome: string;
  submetido_em: string;
  status: ContagemStatus;
  observacao: string | null;
  revisada_por_nome: string | null;
  revisada_em: string | null;
  id_item: string;
  rotulo: string;
  familia: string;
  tamanho: string;
  unidades_por_pacote: number;
  pacotes_fechados: number;
  unidades_avulsas: number;
  total_unidades: number;
}

export function isContagemDetalheLinha(value: unknown): value is ContagemDetalheLinha {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  return (
    typeof candidate.id_contagem === "string" &&
    candidate.id_contagem.length > 0 &&
    typeof candidate.submetido_por_nome === "string" &&
    typeof candidate.submetido_em === "string" &&
    typeof candidate.status === "string" &&
    CONTAGEM_STATUSES.includes(candidate.status as ContagemStatus) &&
    (candidate.observacao === null || typeof candidate.observacao === "string") &&
    (candidate.revisada_por_nome === null || typeof candidate.revisada_por_nome === "string") &&
    (candidate.revisada_em === null || typeof candidate.revisada_em === "string") &&
    typeof candidate.id_item === "string" &&
    typeof candidate.rotulo === "string" &&
    typeof candidate.familia === "string" &&
    typeof candidate.tamanho === "string" &&
    typeof candidate.unidades_por_pacote === "number" &&
    typeof candidate.pacotes_fechados === "number" &&
    typeof candidate.unidades_avulsas === "number" &&
    typeof candidate.total_unidades === "number"
  );
}

// =============================================================================
// Milestone 4E — Consulta de Estoque UI V1. Matches the read RPCs in
// 20260909_003_add_consulta_estoque_read_rpcs.sql (and the labelled-grade
// filter in 20260909_004). Every RPC resolves the session server-side and
// reads only from the latest successful sync. cor_descricao_linx is NEVER
// returned; when a snapshot colour has no dictionary entry, cor_nome_portal /
// cor_familia come back null and cor_codigo is preserved.
// =============================================================================

// buscar_produtos_estoque: one row per produto. Prefix hits on produto rank
// first, partial desc_produto matches second. cores_disponiveis / unidades_total
// are Postgres integer/bigint casts, serialized as JSON numbers.
export interface EstoqueProdutoBusca {
  produto: string;
  desc_produto: string | null;
  tipo_produto: string | null;
  linha: string | null;
  cores_disponiveis: number;
  unidades_total: number;
}

export function isEstoqueProdutoBusca(value: unknown): value is EstoqueProdutoBusca {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  return (
    typeof candidate.produto === "string" &&
    candidate.produto.length > 0 &&
    (candidate.desc_produto === null || typeof candidate.desc_produto === "string") &&
    (candidate.tipo_produto === null || typeof candidate.tipo_produto === "string") &&
    (candidate.linha === null || typeof candidate.linha === "string") &&
    typeof candidate.cores_disponiveis === "number" &&
    typeof candidate.unidades_total === "number"
  );
}

// get_produto_estoque_detalhe: one row per (cor_codigo, tamanho_key) for one
// exact produto, restricted to the labelled grade (tamanho_venda is never
// null here). Zero-quantity sizes are included — the UI renders them blank.
// tamanho_key is internal ordering metadata only and is never shown.
//
// Milestone Price V1 (20260914_002): `preco` is the full/list price for this
// produto+cor (never per-size — repeated on every size row of the same
// colour, same precedent as desc_produto/cor_nome_portal). null means no R3
// price was found for this produto/cor; the UI shows "—", never a
// manufactured value.
//
// Footwear UK/BR size conversion (20260925): `grade` is the Linx size-grade
// code (e.g. "F1"), repeated on every row of the same produto. It is the
// structured signal that both identifies footwear AND its
// Masculino/Feminino/Infantil segmento (see src/lib/conversaoTamanhoCalcado)
// — never inferred from `linha`/`desc_produto` text. null/unrecognized
// grades simply never classify as footwear.
export interface EstoqueProdutoDetalheLinha {
  produto: string;
  desc_produto: string | null;
  tipo_produto: string | null;
  linha: string | null;
  grade: string | null;
  cor_codigo: string;
  cor_nome_portal: string | null;
  cor_familia: string | null;
  tamanho_key: number;
  tamanho_venda: string;
  quantidade_estoque: number;
  preco: number | null;
  sync_concluido_em: string;
}

export function isEstoqueProdutoDetalheLinha(value: unknown): value is EstoqueProdutoDetalheLinha {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  return (
    typeof candidate.produto === "string" &&
    candidate.produto.length > 0 &&
    (candidate.desc_produto === null || typeof candidate.desc_produto === "string") &&
    (candidate.tipo_produto === null || typeof candidate.tipo_produto === "string") &&
    (candidate.linha === null || typeof candidate.linha === "string") &&
    (candidate.grade === null || typeof candidate.grade === "string") &&
    typeof candidate.cor_codigo === "string" &&
    candidate.cor_codigo.length > 0 &&
    (candidate.cor_nome_portal === null || typeof candidate.cor_nome_portal === "string") &&
    (candidate.cor_familia === null || typeof candidate.cor_familia === "string") &&
    typeof candidate.tamanho_key === "number" &&
    typeof candidate.tamanho_venda === "string" &&
    candidate.tamanho_venda.length > 0 &&
    typeof candidate.quantidade_estoque === "number" &&
    (candidate.preco === null || typeof candidate.preco === "number") &&
    typeof candidate.sync_concluido_em === "string"
  );
}

// get_estoque_por_codigo_barra (20261125_001, Barcode Slice 1): exactly one
// row for a non-blank code. `codigo_barra` is always text (leading zeros
// preserved). Every SKU field is null for NAO_ENCONTRADO.
export const ESTOQUE_CODIGO_BARRA_RESULTADOS = [
  "DISPONIVEL",
  "TAMANHO_ESGOTADO",
  "COR_ESGOTADA",
  "REFERENCIA_ESGOTADA",
  "NAO_ENCONTRADO",
] as const;

export type EstoqueCodigoBarraResultadoTipo = (typeof ESTOQUE_CODIGO_BARRA_RESULTADOS)[number];

export interface EstoqueCodigoBarraResultado {
  resultado: EstoqueCodigoBarraResultadoTipo;
  codigo_barra: string;
  produto: string | null;
  desc_produto: string | null;
  cor_codigo: string | null;
  cor_nome_portal: string | null;
  cor_familia: string | null;
  tamanho_key: number | null;
  tamanho_venda: string | null;
  quantidade_estoque: number | null;
  outras_cores_disponiveis: number | null;
  sync_concluido_em: string | null;
}

function isStringOrNull(value: unknown): value is string | null {
  return value === null || typeof value === "string";
}

function isNumberOrNull(value: unknown): value is number | null {
  return value === null || typeof value === "number";
}

export function isEstoqueCodigoBarraResultado(
  value: unknown,
): value is EstoqueCodigoBarraResultado {
  if (typeof value !== "object" || value === null) return false;
  const c = value as Record<string, unknown>;
  const base =
    typeof c.resultado === "string" &&
    (ESTOQUE_CODIGO_BARRA_RESULTADOS as readonly string[]).includes(c.resultado) &&
    typeof c.codigo_barra === "string" &&
    isStringOrNull(c.produto) &&
    isStringOrNull(c.desc_produto) &&
    isStringOrNull(c.cor_codigo) &&
    isStringOrNull(c.cor_nome_portal) &&
    isStringOrNull(c.cor_familia) &&
    isNumberOrNull(c.tamanho_key) &&
    isStringOrNull(c.tamanho_venda) &&
    isNumberOrNull(c.quantidade_estoque) &&
    isNumberOrNull(c.outras_cores_disponiveis) &&
    isStringOrNull(c.sync_concluido_em);
  if (!base) return false;
  // A recognized barcode always carries its SKU identity.
  if (c.resultado !== "NAO_ENCONTRADO") {
    return (
      typeof c.produto === "string" &&
      c.produto.length > 0 &&
      typeof c.cor_codigo === "string" &&
      c.cor_codigo.length > 0 &&
      typeof c.tamanho_key === "number"
    );
  }
  return true;
}

// =============================================================================
// Escala Admin upload (V1.1). Matches escala_processar_importacao and
// get_escala_publicacoes_historico in
// 20260914_004_add_escala_processar_importacao_rpc.sql /
// 20260914_006_fix_escala_historico_stable_session_bug.sql. The raw workbook
// status values ("trabalho"/"folga"/"ferias") are distinct from EscalaSecao
// above — EscalaSecao is the derived display section (manha/tarde/...),
// while these are the literal escala_entradas.status values the import RPC
// reads/writes.
// =============================================================================

export type EscalaEntradaStatus = "trabalho" | "folga" | "ferias";

const ESCALA_ENTRADA_STATUSES: readonly EscalaEntradaStatus[] = ["trabalho", "folga", "ferias"];

function isEscalaEntradaStatusOrNull(value: unknown): value is EscalaEntradaStatus | null {
  return (
    value === null ||
    (typeof value === "string" && ESCALA_ENTRADA_STATUSES.includes(value as EscalaEntradaStatus))
  );
}

export type EscalaImportacaoStatus = "bloqueado" | "pronto" | "publicado";

const ESCALA_IMPORTACAO_STATUSES: readonly EscalaImportacaoStatus[] = [
  "bloqueado",
  "pronto",
  "publicado",
];

export interface EscalaImportacaoMensagem {
  codigo: string;
  mensagem: string;
}

function isEscalaImportacaoMensagem(value: unknown): value is EscalaImportacaoMensagem {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  return typeof candidate.codigo === "string" && typeof candidate.mensagem === "string";
}

export type EscalaImportacaoDiffTipo = "adicionado" | "removido" | "alterado";

const ESCALA_DIFF_TIPOS: readonly EscalaImportacaoDiffTipo[] = [
  "adicionado",
  "removido",
  "alterado",
];

export interface EscalaImportacaoDiffItem {
  tipo: EscalaImportacaoDiffTipo;
  id_funcionario: string;
  apelido: string;
  data: string;
  de_status: EscalaEntradaStatus | null;
  de_hora_inicio: string | null;
  de_hora_fim: string | null;
  para_status: EscalaEntradaStatus | null;
  para_hora_inicio: string | null;
  para_hora_fim: string | null;
}

function isEscalaImportacaoDiffItem(value: unknown): value is EscalaImportacaoDiffItem {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  return (
    typeof candidate.tipo === "string" &&
    ESCALA_DIFF_TIPOS.includes(candidate.tipo as EscalaImportacaoDiffTipo) &&
    typeof candidate.id_funcionario === "string" &&
    typeof candidate.apelido === "string" &&
    typeof candidate.data === "string" &&
    isEscalaEntradaStatusOrNull(candidate.de_status) &&
    (candidate.de_hora_inicio === null || typeof candidate.de_hora_inicio === "string") &&
    (candidate.de_hora_fim === null || typeof candidate.de_hora_fim === "string") &&
    isEscalaEntradaStatusOrNull(candidate.para_status) &&
    (candidate.para_hora_inicio === null || typeof candidate.para_hora_inicio === "string") &&
    (candidate.para_hora_fim === null || typeof candidate.para_hora_fim === "string")
  );
}

export interface EscalaImportacaoContadores {
  funcionarios: number;
  dias: number;
  registros: number;
}

export interface EscalaImportacaoResultado {
  status: EscalaImportacaoStatus;
  mes_referencia: string;
  bloqueios: EscalaImportacaoMensagem[];
  avisos: EscalaImportacaoMensagem[];
  diff: EscalaImportacaoDiffItem[];
  contadores: EscalaImportacaoContadores;
  is_revisao: boolean | null;
  publicacao_id: string | null;
  publicacao_anterior_id: string | null;
}

export function isEscalaImportacaoResultado(value: unknown): value is EscalaImportacaoResultado {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  if (
    typeof candidate.status !== "string" ||
    !ESCALA_IMPORTACAO_STATUSES.includes(candidate.status as EscalaImportacaoStatus) ||
    typeof candidate.mes_referencia !== "string" ||
    !Array.isArray(candidate.bloqueios) ||
    !candidate.bloqueios.every(isEscalaImportacaoMensagem) ||
    !Array.isArray(candidate.avisos) ||
    !candidate.avisos.every(isEscalaImportacaoMensagem) ||
    !Array.isArray(candidate.diff) ||
    !candidate.diff.every(isEscalaImportacaoDiffItem) ||
    typeof candidate.contadores !== "object" ||
    candidate.contadores === null ||
    (candidate.is_revisao !== null && typeof candidate.is_revisao !== "boolean") ||
    (candidate.publicacao_id !== null && typeof candidate.publicacao_id !== "string") ||
    (candidate.publicacao_anterior_id !== null &&
      typeof candidate.publicacao_anterior_id !== "string")
  ) {
    return false;
  }
  const contadores = candidate.contadores as Record<string, unknown>;
  return (
    typeof contadores.funcionarios === "number" &&
    typeof contadores.dias === "number" &&
    typeof contadores.registros === "number"
  );
}

export interface EscalaPublicacaoHistorico {
  id: string;
  mes_referencia: string;
  publicado_em: string;
  publicado_por_nome: string;
  nome_arquivo: string | null;
  ativa: boolean;
  total_registros: number;
  versao: number;
}

export function isEscalaPublicacaoHistorico(value: unknown): value is EscalaPublicacaoHistorico {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  return (
    typeof candidate.id === "string" &&
    candidate.id.length > 0 &&
    typeof candidate.mes_referencia === "string" &&
    typeof candidate.publicado_em === "string" &&
    typeof candidate.publicado_por_nome === "string" &&
    (candidate.nome_arquivo === null || typeof candidate.nome_arquivo === "string") &&
    typeof candidate.ativa === "boolean" &&
    typeof candidate.total_registros === "number" &&
    typeof candidate.versao === "number"
  );
}

// get_estoque_freshness: zero or one row. The timestamp is the completion of
// the latest successful complete inventory sync (a failed/in-progress
// execution is invisible to this RPC by construction).
export interface EstoqueFreshness {
  sync_concluido_em: string;
}

export function isEstoqueFreshness(value: unknown): value is EstoqueFreshness {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  return typeof candidate.sync_concluido_em === "string" && candidate.sync_concluido_em.length > 0;
}

// -----------------------------------------------------------------------------
// Consulta de Estoque — Termos de busca V1 (20260915_001).
// -----------------------------------------------------------------------------

export type TermoBuscaStatus = "pendente" | "aprovado" | "rejeitado" | "desativado";

const TERMO_BUSCA_STATUSES: readonly TermoBuscaStatus[] = [
  "pendente",
  "aprovado",
  "rejeitado",
  "desativado",
];

function isTermoBuscaStatus(value: unknown): value is TermoBuscaStatus {
  return typeof value === "string" && (TERMO_BUSCA_STATUSES as readonly string[]).includes(value);
}

// get_produto_termos_busca: approved terms of one produto plus the caller's
// own pending suggestions — never other employees' pending/rejected rows.
export interface ProdutoTermoBusca {
  id: string;
  termo: string;
  status: TermoBuscaStatus;
}

export function isProdutoTermoBusca(value: unknown): value is ProdutoTermoBusca {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  return (
    typeof candidate.id === "string" &&
    candidate.id.length > 0 &&
    typeof candidate.termo === "string" &&
    candidate.termo.length > 0 &&
    isTermoBuscaStatus(candidate.status)
  );
}

// get_termos_busca_pendentes: the moderation queue, oldest first, with the
// context an admin needs to decide (current approved terms of the produto and
// how many OTHER produtos already carry the same term as approved).
export interface TermoBuscaPendente {
  id: string;
  produto: string;
  desc_produto: string | null;
  termo: string;
  sugerido_por_nome: string;
  sugerido_em: string;
  termos_aprovados: string[];
  outros_produtos_mesmo_termo: number;
}

export function isTermoBuscaPendente(value: unknown): value is TermoBuscaPendente {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  return (
    typeof candidate.id === "string" &&
    candidate.id.length > 0 &&
    typeof candidate.produto === "string" &&
    candidate.produto.length > 0 &&
    (candidate.desc_produto === null || typeof candidate.desc_produto === "string") &&
    typeof candidate.termo === "string" &&
    typeof candidate.sugerido_por_nome === "string" &&
    typeof candidate.sugerido_em === "string" &&
    Array.isArray(candidate.termos_aprovados) &&
    candidate.termos_aprovados.every((t) => typeof t === "string") &&
    typeof candidate.outros_produtos_mesmo_termo === "number"
  );
}

// get_termos_busca_produto_admin: every row of one produto (all statuses)
// with its audit trail. `termo` is the current/final value; `termo_sugerido`
// is what was originally submitted (differs only after "Editar e aprovar").
export interface TermoBuscaAdmin {
  id: string;
  termo: string;
  termo_sugerido: string;
  status: TermoBuscaStatus;
  origem: "sugestao" | "admin";
  sugerido_por_nome: string;
  sugerido_em: string;
  moderado_por_nome: string | null;
  moderado_em: string | null;
  desativado_por_nome: string | null;
  desativado_em: string | null;
  reativado_em: string | null;
}

export function isTermoBuscaAdmin(value: unknown): value is TermoBuscaAdmin {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  const optionalString = (v: unknown) => v === null || typeof v === "string";
  return (
    typeof candidate.id === "string" &&
    candidate.id.length > 0 &&
    typeof candidate.termo === "string" &&
    typeof candidate.termo_sugerido === "string" &&
    isTermoBuscaStatus(candidate.status) &&
    (candidate.origem === "sugestao" || candidate.origem === "admin") &&
    typeof candidate.sugerido_por_nome === "string" &&
    typeof candidate.sugerido_em === "string" &&
    optionalString(candidate.moderado_por_nome) &&
    optionalString(candidate.moderado_em) &&
    optionalString(candidate.desativado_por_nome) &&
    optionalString(candidate.desativado_em) &&
    optionalString(candidate.reativado_em)
  );
}

// =============================================================================
// Limpeza V1 — Varrer / Passar pano automated cleaning assignments. See
// supabase/migrations/20260925_101_add_limpeza_schema.sql and
// 20260925_102_add_limpeza_rpcs.sql.
// =============================================================================

export type LimpezaTurno = "manha" | "tarde";
export type LimpezaTarefa = "varrer" | "passar_pano";
export type LimpezaStatus = "pendente" | "concluida" | "conflito" | "sem_candidato";

const LIMPEZA_TURNOS: readonly LimpezaTurno[] = ["manha", "tarde"];
const LIMPEZA_TAREFAS: readonly LimpezaTarefa[] = ["varrer", "passar_pano"];
const LIMPEZA_STATUS: readonly LimpezaStatus[] = [
  "pendente",
  "concluida",
  "conflito",
  "sem_candidato",
];

// get_limpeza_dia — one calendar day's four slots (manha/tarde x
// varrer/passar_pano). funcionario_* are null only when status is
// sem_candidato (generation found nobody eligible that shift).
export interface LimpezaAtribuicaoDia {
  id: string;
  data: string;
  turno: LimpezaTurno;
  tarefa: LimpezaTarefa;
  funcionario_id: string | null;
  funcionario_nome: string | null;
  funcionario_apelido: string | null;
  origem: "automatica" | "manual";
  bloqueada: boolean;
  status: LimpezaStatus;
  concluido_por_apelido: string | null;
  concluido_em: string | null;
  conflito_motivo: string | null;
}

export function isLimpezaAtribuicaoDia(value: unknown): value is LimpezaAtribuicaoDia {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  const optionalString = (v: unknown) => v === null || typeof v === "string";
  return (
    typeof candidate.id === "string" &&
    candidate.id.length > 0 &&
    typeof candidate.data === "string" &&
    typeof candidate.turno === "string" &&
    LIMPEZA_TURNOS.includes(candidate.turno as LimpezaTurno) &&
    typeof candidate.tarefa === "string" &&
    LIMPEZA_TAREFAS.includes(candidate.tarefa as LimpezaTarefa) &&
    optionalString(candidate.funcionario_id) &&
    optionalString(candidate.funcionario_nome) &&
    optionalString(candidate.funcionario_apelido) &&
    (candidate.origem === "automatica" || candidate.origem === "manual") &&
    typeof candidate.bloqueada === "boolean" &&
    typeof candidate.status === "string" &&
    LIMPEZA_STATUS.includes(candidate.status as LimpezaStatus) &&
    optionalString(candidate.concluido_por_apelido) &&
    optionalString(candidate.concluido_em) &&
    optionalString(candidate.conflito_motivo)
  );
}

// get_limpeza_mes — one row per currently-eligible funcionario, alphabetical.
// nao_concluidos counts only past (data < hoje Manaus), not-yet-completed
// assignments — future/today's still-open assignments never count as
// "não concluído" (they are not overdue).
export interface LimpezaResumoMensal {
  funcionario_id: string;
  funcionario_nome: string;
  funcionario_apelido: string;
  varrer_atribuidos: number;
  passar_pano_atribuidos: number;
  total: number;
  concluidos: number;
  nao_concluidos: number;
}

export function isLimpezaResumoMensal(value: unknown): value is LimpezaResumoMensal {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  return (
    typeof candidate.funcionario_id === "string" &&
    typeof candidate.funcionario_nome === "string" &&
    typeof candidate.funcionario_apelido === "string" &&
    typeof candidate.varrer_atribuidos === "number" &&
    typeof candidate.passar_pano_atribuidos === "number" &&
    typeof candidate.total === "number" &&
    typeof candidate.concluidos === "number" &&
    typeof candidate.nao_concluidos === "number"
  );
}

// get_limpeza_atribuicoes_mes — Gerente/Administrador only: every assignment
// for the month (not just exceptions), for the Gerenciar "Atribuições do
// mês" management list.
export interface LimpezaAtribuicaoMes {
  id: string;
  data: string;
  turno: LimpezaTurno;
  tarefa: LimpezaTarefa;
  funcionario_id: string | null;
  funcionario_apelido: string | null;
  origem: "automatica" | "manual";
  bloqueada: boolean;
  status: LimpezaStatus;
}

export function isLimpezaAtribuicaoMes(value: unknown): value is LimpezaAtribuicaoMes {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  const optionalString = (v: unknown) => v === null || typeof v === "string";
  return (
    typeof candidate.id === "string" &&
    candidate.id.length > 0 &&
    typeof candidate.data === "string" &&
    typeof candidate.turno === "string" &&
    LIMPEZA_TURNOS.includes(candidate.turno as LimpezaTurno) &&
    typeof candidate.tarefa === "string" &&
    LIMPEZA_TAREFAS.includes(candidate.tarefa as LimpezaTarefa) &&
    optionalString(candidate.funcionario_id) &&
    optionalString(candidate.funcionario_apelido) &&
    (candidate.origem === "automatica" || candidate.origem === "manual") &&
    typeof candidate.bloqueada === "boolean" &&
    typeof candidate.status === "string" &&
    LIMPEZA_STATUS.includes(candidate.status as LimpezaStatus)
  );
}

// get_limpeza_gerencial_mes — Gerente/Administrador exceptions list:
// conflicts, manual overrides, sem_candidato slots, missed (past+pendente).
export interface LimpezaGerencialItem {
  id: string;
  data: string;
  turno: LimpezaTurno;
  tarefa: LimpezaTarefa;
  funcionario_apelido: string | null;
  origem: "automatica" | "manual";
  bloqueada: boolean;
  status: LimpezaStatus;
  conflito_motivo: string | null;
  atrasada: boolean;
}

export function isLimpezaGerencialItem(value: unknown): value is LimpezaGerencialItem {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  const optionalString = (v: unknown) => v === null || typeof v === "string";
  return (
    typeof candidate.id === "string" &&
    candidate.id.length > 0 &&
    typeof candidate.data === "string" &&
    typeof candidate.turno === "string" &&
    LIMPEZA_TURNOS.includes(candidate.turno as LimpezaTurno) &&
    typeof candidate.tarefa === "string" &&
    LIMPEZA_TAREFAS.includes(candidate.tarefa as LimpezaTarefa) &&
    optionalString(candidate.funcionario_apelido) &&
    (candidate.origem === "automatica" || candidate.origem === "manual") &&
    typeof candidate.bloqueada === "boolean" &&
    typeof candidate.status === "string" &&
    LIMPEZA_STATUS.includes(candidate.status as LimpezaStatus) &&
    optionalString(candidate.conflito_motivo) &&
    typeof candidate.atrasada === "boolean"
  );
}

// limpeza_concluir_atribuicao — single-row result.
export interface LimpezaConclusao {
  id: string;
  status: LimpezaStatus;
  concluido_por_apelido: string | null;
  concluido_em: string | null;
}

export function isLimpezaConclusao(value: unknown): value is LimpezaConclusao {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  const optionalString = (v: unknown) => v === null || typeof v === "string";
  return (
    typeof candidate.id === "string" &&
    candidate.id.length > 0 &&
    typeof candidate.status === "string" &&
    LIMPEZA_STATUS.includes(candidate.status as LimpezaStatus) &&
    optionalString(candidate.concluido_por_apelido) &&
    optionalString(candidate.concluido_em)
  );
}

// get_limpeza_sync_pendencias — Gerente/Administrador only: dates whose most
// recent Escala-publish-triggered (or manual) sync attempt is unresolved.
export interface LimpezaSyncPendencia {
  data: string;
  falhou_em: string;
  motivo: string | null;
}

export function isLimpezaSyncPendencia(value: unknown): value is LimpezaSyncPendencia {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  return (
    typeof candidate.data === "string" &&
    typeof candidate.falhou_em === "string" &&
    (candidate.motivo === null || typeof candidate.motivo === "string")
  );
}

// =============================================================================
// Estoque — Organização Semanal V1. See
// supabase/migrations/20260927_101_add_estoque_organizacao_semanal_schema.sql
// and 20260927_106_add_estoque_organizacao_progresso_rpcs.sql.
// =============================================================================

// Shared row shape returned by both get_estoque_organizacao_semana (always
// the current week, everyone) and get_estoque_organizacao_gerencial_semana
// (any week, Gerente/Administrador only).
export interface EstoqueOrganizacaoAtribuicaoSemana {
  id: string;
  funcionario_id: string;
  funcionario_nome: string;
  funcionario_apelido: string;
  numero_estante: number;
  prateleiras_concluidas: number;
  concluido_por_apelido: string | null;
  concluido_em: string | null;
  atualizado_em: string;
  semana_inicio: string;
}

export function isEstoqueOrganizacaoAtribuicaoSemana(
  value: unknown,
): value is EstoqueOrganizacaoAtribuicaoSemana {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  const optionalString = (v: unknown) => v === null || typeof v === "string";
  return (
    typeof candidate.id === "string" &&
    candidate.id.length > 0 &&
    typeof candidate.funcionario_id === "string" &&
    typeof candidate.funcionario_nome === "string" &&
    typeof candidate.funcionario_apelido === "string" &&
    typeof candidate.numero_estante === "number" &&
    typeof candidate.prateleiras_concluidas === "number" &&
    optionalString(candidate.concluido_por_apelido) &&
    optionalString(candidate.concluido_em) &&
    typeof candidate.atualizado_em === "string" &&
    typeof candidate.semana_inicio === "string"
  );
}

// estoque_organizacao_atualizar_progresso / estoque_organizacao_concluir_estante
export interface EstoqueOrganizacaoProgresso {
  id: string;
  prateleiras_concluidas: number;
  concluido_por_apelido: string | null;
  concluido_em: string | null;
  atualizado_em: string;
}

export function isEstoqueOrganizacaoProgresso(
  value: unknown,
): value is EstoqueOrganizacaoProgresso {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  const optionalString = (v: unknown) => v === null || typeof v === "string";
  return (
    typeof candidate.id === "string" &&
    candidate.id.length > 0 &&
    typeof candidate.prateleiras_concluidas === "number" &&
    optionalString(candidate.concluido_por_apelido) &&
    optionalString(candidate.concluido_em) &&
    typeof candidate.atualizado_em === "string"
  );
}

// get_estoque_organizacao_sync_pendencias — Gerente/Administrador only.
export interface EstoqueOrganizacaoSyncPendencia {
  semana_inicio: string;
  falhou_em: string;
  motivo: string | null;
}

export function isEstoqueOrganizacaoSyncPendencia(
  value: unknown,
): value is EstoqueOrganizacaoSyncPendencia {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  return (
    typeof candidate.semana_inicio === "string" &&
    typeof candidate.falhou_em === "string" &&
    (candidate.motivo === null || typeof candidate.motivo === "string")
  );
}

// =============================================================================
// Treinamento V1 (Slice 1 — database/runtime contract)
//
// Shapes returned by the Treinamento RPCs in
// supabase/migrations/20260923021020_add_treinamento_v1_foundation.sql. No hooks
// or components consume these yet; they are here so Slice 1 and Slice 2 agree
// on one definition rather than two.
// =============================================================================

export type TreinamentoBlocoTipo = "texto" | "cenario";

/** Machine values, never UI wording. Labels live in config/constants.ts. */
export type TreinamentoClassificacao = "best" | "acceptable" | "needs_improvement";

const TREINAMENTO_CLASSIFICACOES: readonly TreinamentoClassificacao[] = [
  "best",
  "acceptable",
  "needs_improvement",
];

export function isTreinamentoClassificacao(value: unknown): value is TreinamentoClassificacao {
  return (
    typeof value === "string" &&
    TREINAMENTO_CLASSIFICACOES.includes(value as TreinamentoClassificacao)
  );
}

/** Block-level principle ids — the same ids as config/principios.ts. */
export const TREINAMENTO_PRINCIPIO_IDS = [
  "integridade",
  "foco-no-cliente",
  "colaboracao",
  "transparencia",
  "qualidade",
] as const;

export type TreinamentoPrincipioId = (typeof TREINAMENTO_PRINCIPIO_IDS)[number];

export interface TreinamentoConteudoTexto {
  titulo?: string;
  paragrafos: string[];
  destaques?: string[];
}

/**
 * `classificacao` and `feedback` are absent until this attempt has answered the
 * block — abrir_treinamento strips them from unanswered scenarios server-side.
 */
export interface TreinamentoOpcao {
  id: string;
  texto: string;
  classificacao?: TreinamentoClassificacao;
  feedback?: string;
}

export interface TreinamentoConteudoCenario {
  situacao: string;
  pergunta: string;
  opcoes: TreinamentoOpcao[];
  /** Withheld until answered, same rule as the option fields above. */
  fechamento?: string | null;
}

export interface TreinamentoRespostaRegistrada {
  id_opcao: string;
  classificacao: TreinamentoClassificacao;
  respondido_em: string;
}

export interface TreinamentoBloco {
  id: string;
  ordem: number;
  tipo: TreinamentoBlocoTipo;
  principios: TreinamentoPrincipioId[];
  conteudo: TreinamentoConteudoTexto | TreinamentoConteudoCenario;
  /** null while unanswered in this attempt. */
  resposta: TreinamentoRespostaRegistrada | null;
}

/** get_treinamentos_disponiveis — one row per module with a current publication. */
export type TreinamentoEstado = "nao_iniciado" | "em_andamento" | "concluido";

export interface TreinamentoDisponivel {
  id_modulo: string;
  slug: string;
  titulo: string;
  resumo: string | null;
  duracao_estimada_min: number | null;
  total_blocos: number;
  id_versao_publicada: string;
  estado: TreinamentoEstado;
  concluido_em: string | null;
}

export function isTreinamentoDisponivel(value: unknown): value is TreinamentoDisponivel {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  return (
    typeof candidate.id_modulo === "string" &&
    candidate.id_modulo.length > 0 &&
    typeof candidate.slug === "string" &&
    candidate.slug.length > 0 &&
    typeof candidate.titulo === "string" &&
    (candidate.resumo === null || typeof candidate.resumo === "string") &&
    (candidate.duracao_estimada_min === null ||
      typeof candidate.duracao_estimada_min === "number") &&
    typeof candidate.total_blocos === "number" &&
    typeof candidate.id_versao_publicada === "string" &&
    (candidate.estado === "nao_iniciado" ||
      candidate.estado === "em_andamento" ||
      candidate.estado === "concluido") &&
    (candidate.concluido_em === null || typeof candidate.concluido_em === "string")
  );
}

/**
 * abrir_treinamento. `modo` is "revisao" when the employee already completed
 * the current published version — the attempt is then read-only.
 */
export type TreinamentoModo = "andamento" | "revisao";

export interface AbrirTreinamentoResult {
  modulo: {
    id: string;
    slug: string;
    titulo: string;
    resumo: string | null;
    duracao_estimada_min: number | null;
  };
  versao: { id: string; numero: number; status: string };
  progresso: {
    id: string;
    tentativa: number;
    status: "em_andamento" | "concluido";
    id_bloco_atual: string | null;
    iniciado_em: string;
    concluido_em: string | null;
  };
  modo: TreinamentoModo;
  blocos: TreinamentoBloco[];
}

export function isAbrirTreinamentoResult(value: unknown): value is AbrirTreinamentoResult {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  const progresso = candidate.progresso as Record<string, unknown> | null | undefined;
  return (
    typeof candidate.modulo === "object" &&
    candidate.modulo !== null &&
    typeof candidate.versao === "object" &&
    candidate.versao !== null &&
    typeof progresso === "object" &&
    progresso !== null &&
    typeof progresso.id === "string" &&
    (candidate.modo === "andamento" || candidate.modo === "revisao") &&
    Array.isArray(candidate.blocos)
  );
}

/** responder_cenario_treinamento — the evaluation withheld until now. */
export interface ResponderCenarioResult {
  id_bloco: string;
  id_opcao: string;
  classificacao: TreinamentoClassificacao;
  feedback: string;
  melhor: { id: string; texto: string; feedback: string };
  fechamento: string | null;
  /** true when this exact answer was already recorded (idempotent replay). */
  ja_respondida: boolean;
}

export function isResponderCenarioResult(value: unknown): value is ResponderCenarioResult {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  return (
    typeof candidate.id_bloco === "string" &&
    typeof candidate.id_opcao === "string" &&
    isTreinamentoClassificacao(candidate.classificacao) &&
    typeof candidate.feedback === "string" &&
    typeof candidate.melhor === "object" &&
    candidate.melhor !== null &&
    typeof candidate.ja_respondida === "boolean"
  );
}

/** avancar_treinamento — `avancou` is false when the destination was behind. */
export interface AvancarTreinamentoResult {
  id_bloco_atual: string | null;
  ordem: number;
  avancou: boolean;
}

/** concluir_treinamento — drives the completion screen. */
export interface ConcluirTreinamentoResult {
  id_progresso: string;
  concluido_em: string;
  total_cenarios: number;
  resumo: Record<TreinamentoClassificacao, number>;
  ja_concluido: boolean;
}

// -----------------------------------------------------------------------------
// Admin authoring (no UI in Slice 1 — that is Slice 3)
// -----------------------------------------------------------------------------

/** get_treinamentos_admin */
export interface TreinamentoAdminRow {
  id_modulo: string;
  slug: string;
  ordem_exibicao: number;
  arquivado: boolean;
  titulo_atual: string;
  id_versao_publicada: string | null;
  versao_publicada: number | null;
  publicado_em: string | null;
  publicado_por_nome: string | null;
  id_versao_rascunho: string | null;
  versao_rascunho: number | null;
  rascunho_atualizado_em: string | null;
  total_versoes: number;
  total_concluidos: number;
}

export function isTreinamentoAdminRow(value: unknown): value is TreinamentoAdminRow {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  return (
    typeof candidate.id_modulo === "string" &&
    candidate.id_modulo.length > 0 &&
    typeof candidate.slug === "string" &&
    typeof candidate.arquivado === "boolean" &&
    typeof candidate.total_versoes === "number" &&
    typeof candidate.total_concluidos === "number"
  );
}

export type TreinamentoVersaoStatus = "rascunho" | "publicada" | "arquivada";

/** get_treinamento_versao_admin — any version, nothing stripped. */
export interface TreinamentoVersaoAdmin {
  modulo: { id: string; slug: string; ordem_exibicao: number; arquivado: boolean };
  versao: {
    id: string;
    numero: number;
    status: TreinamentoVersaoStatus;
    titulo: string;
    resumo: string | null;
    duracao_estimada_min: number | null;
    derivada_de: string | null;
    criado_em: string;
    atualizado_em: string;
    publicado_em: string | null;
    arquivado_em: string | null;
  };
  blocos: Array<{
    id: string;
    ordem: number;
    tipo: TreinamentoBlocoTipo;
    principios: TreinamentoPrincipioId[];
    conteudo: TreinamentoConteudoTexto | TreinamentoConteudoCenario;
    origem_bloco_id: string | null;
  }>;
}

/** salvar_rascunho_treinamento */
export interface SalvarRascunhoTreinamentoResult {
  id_versao: string;
  total_blocos: number;
  atualizado_em: string;
}

/**
 * treinamento_processar_importacao — the same call validates (p_aplicar false)
 * and applies (true), so the preview can never disagree with what is written.
 */
export interface TreinamentoImportacaoErro {
  bloco: number | null;
  campo: string;
  codigo: string;
}

export interface TreinamentoImportacaoResult {
  status: "pronto" | "aplicado" | "erro";
  id_versao: string;
  erros: TreinamentoImportacaoErro[];
  avisos: string[];
  previa: {
    titulo: string;
    resumo: string | null;
    duracao_estimada_min: number | null;
    total_blocos: number;
    blocos: Array<{
      ordem: number;
      tipo: TreinamentoBlocoTipo;
      principios: TreinamentoPrincipioId[];
      titulo: string | null;
    }>;
  } | null;
}

/** publicar_rascunho_treinamento */
export interface PublicarRascunhoTreinamentoResult {
  id_versao: string;
  versao: number;
  publicado_em: string;
  total_blocos: number;
  /** The version archived by this publication; null on a first publication. */
  versao_anterior: string | null;
}

// get_candidatos_imagem_pendentes (Trello #10, Slice 4B): the reviewer queue,
// oldest first. `galeria` is the retained Lacoste gallery (jsonb array of
// { desktopUrl, type, alt }) and `avaliacoes_ia` is scoring_notes.images, the
// per-gallery-index AI evaluation. Both are loosely typed on purpose: the
// elegibility logic in lib/produtoImagens treats anything unexpected as
// "not eligible" instead of trusting the shape.
export interface CandidatoImagemPendente {
  id: string;
  produto: string;
  cor_codigo: string;
  lacoste_product_name: string | null;
  lacoste_color_label: string | null;
  resolved_url: string | null;
  galeria: unknown;
  primary_candidate_url: string | null;
  primary_candidate_reason: string | null;
  secondary_candidate_url: string | null;
  secondary_candidate_reason: string | null;
  confianca: string | null;
  avaliacoes_ia: unknown;
  limitacoes: string[] | null;
  criado_em: string;
  // Trello #64 (20261201_002). A missing AI evaluation is a state, never a rejection.
  estado: EstadoCandidatoImagem;
  pontuacao_tentativas: number;
  origem: OrigemCandidatoImagem;
  /** Administrator's reason when the candidate came from a correction or reacquisition. */
  origem_motivo: string | null;
  exige_aprovacao_humana: boolean;
}

export const ESTADOS_CANDIDATO_IMAGEM = [
  "pronta",
  "aguardando_avaliacao",
  "avaliacao_esgotada",
  "sem_imagem_elegivel",
] as const;
export type EstadoCandidatoImagem = (typeof ESTADOS_CANDIDATO_IMAGEM)[number];

export type OrigemCandidatoImagem = "aquisicao" | "reaquisicao" | "correcao";
const ORIGENS_CANDIDATO_IMAGEM: readonly string[] = ["aquisicao", "reaquisicao", "correcao"];

export function isCandidatoImagemPendente(value: unknown): value is CandidatoImagemPendente {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  const optionalString = (v: unknown) => v === null || typeof v === "string";
  return (
    typeof candidate.id === "string" &&
    candidate.id.length > 0 &&
    typeof candidate.produto === "string" &&
    candidate.produto.length > 0 &&
    typeof candidate.cor_codigo === "string" &&
    candidate.cor_codigo.length > 0 &&
    optionalString(candidate.lacoste_product_name) &&
    optionalString(candidate.lacoste_color_label) &&
    optionalString(candidate.resolved_url) &&
    optionalString(candidate.primary_candidate_url) &&
    optionalString(candidate.primary_candidate_reason) &&
    optionalString(candidate.secondary_candidate_url) &&
    optionalString(candidate.secondary_candidate_reason) &&
    optionalString(candidate.confianca) &&
    (candidate.limitacoes === null ||
      (Array.isArray(candidate.limitacoes) &&
        candidate.limitacoes.every((l) => typeof l === "string"))) &&
    typeof candidate.criado_em === "string" &&
    (ESTADOS_CANDIDATO_IMAGEM as readonly unknown[]).includes(candidate.estado) &&
    typeof candidate.pontuacao_tentativas === "number" &&
    ORIGENS_CANDIDATO_IMAGEM.includes(candidate.origem as string) &&
    optionalString(candidate.origem_motivo) &&
    typeof candidate.exige_aprovacao_humana === "boolean"
  );
}

// get_aprovacoes_imagem_auditoria (Trello #64): approved candidates with their
// final selection (Lacoste CDN URLs) and publication state, newest first.
export type OrigemAprovacaoImagem = "automatica" | "humana" | "excecao";
export type StatusPublicacaoImagem =
  "pendente" | "ativa" | "substituida" | "revogada" | "cancelada";

export interface AprovacaoImagemAuditoria {
  candidato_id: string;
  produto: string;
  cor_codigo: string;
  lacoste_product_name: string | null;
  lacoste_color_label: string | null;
  origem_aprovacao: OrigemAprovacaoImagem;
  aprovado_em: string;
  /** Reviewer nickname; null for automatic approvals (no fictitious reviewer). */
  aprovado_por: string | null;
  politica_versao: string | null;
  categoria: string | null;
  aprovacao_motivo: string | null;
  revisao_observacao: string | null;
  final_primary_url: string;
  final_secondary_url: string | null;
  candidato_origem: OrigemCandidatoImagem;
  publicacao_id: string | null;
  publicacao_status: StatusPublicacaoImagem | null;
  publicado_em: string | null;
  publicacao_encerrada_em: string | null;
  publicacao_motivo_encerramento: string | null;
  /** Corrections and reacquisitions start only from the most recent candidate of a colour. */
  mais_recente: boolean;
  /** A pending candidate or an open reacquisition already exists for the colour. */
  correcao_em_andamento: boolean;
}

const ORIGENS_APROVACAO: readonly string[] = ["automatica", "humana", "excecao"];
const STATUS_PUBLICACAO: readonly string[] = [
  "pendente",
  "ativa",
  "substituida",
  "revogada",
  "cancelada",
];

export function isAprovacaoImagemAuditoria(value: unknown): value is AprovacaoImagemAuditoria {
  if (typeof value !== "object" || value === null) return false;
  const row = value as Record<string, unknown>;
  const optionalString = (v: unknown) => v === null || typeof v === "string";
  return (
    typeof row.candidato_id === "string" &&
    typeof row.produto === "string" &&
    typeof row.cor_codigo === "string" &&
    optionalString(row.lacoste_product_name) &&
    optionalString(row.lacoste_color_label) &&
    ORIGENS_APROVACAO.includes(row.origem_aprovacao as string) &&
    typeof row.aprovado_em === "string" &&
    optionalString(row.aprovado_por) &&
    optionalString(row.politica_versao) &&
    optionalString(row.categoria) &&
    optionalString(row.aprovacao_motivo) &&
    optionalString(row.revisao_observacao) &&
    typeof row.final_primary_url === "string" &&
    optionalString(row.final_secondary_url) &&
    ORIGENS_CANDIDATO_IMAGEM.includes(row.candidato_origem as string) &&
    optionalString(row.publicacao_id) &&
    (row.publicacao_status === null ||
      STATUS_PUBLICACAO.includes(row.publicacao_status as string)) &&
    optionalString(row.publicado_em) &&
    optionalString(row.publicacao_encerrada_em) &&
    optionalString(row.publicacao_motivo_encerramento) &&
    typeof row.mais_recente === "boolean" &&
    typeof row.correcao_em_andamento === "boolean"
  );
}

// get_historico_imagem_cor (Trello #64): read-only timeline of one colour.
export interface EventoHistoricoImagem {
  ocorrido_em: string;
  tipo: string;
  funcionario: string | null;
  motivo: string | null;
  candidato_id: string | null;
  publicacao_id: string | null;
  detalhes: unknown;
}

export function isEventoHistoricoImagem(value: unknown): value is EventoHistoricoImagem {
  if (typeof value !== "object" || value === null) return false;
  const row = value as Record<string, unknown>;
  const optionalString = (v: unknown) => v === null || typeof v === "string";
  return (
    typeof row.ocorrido_em === "string" &&
    typeof row.tipo === "string" &&
    optionalString(row.funcionario) &&
    optionalString(row.motivo) &&
    optionalString(row.candidato_id) &&
    optionalString(row.publicacao_id)
  );
}

// get_reaquisicoes_imagem_pendentes / get_candidatos_imagem_rejeitados
// (20261201_004): outstanding reacquisition requests and rejected candidates
// that can be requested again.
export interface ReaquisicaoImagemPendente {
  evento_id: string;
  produto: string;
  cor_codigo: string;
  lacoste_product_name: string | null;
  lacoste_color_label: string | null;
  solicitado_em: string;
  solicitado_por: string | null;
  motivo: string;
  candidato_id: string | null;
}

export interface CandidatoImagemRejeitado {
  candidato_id: string;
  produto: string;
  cor_codigo: string;
  lacoste_product_name: string | null;
  lacoste_color_label: string | null;
  rejeitado_em: string | null;
  rejeitado_por: string | null;
  motivo: string | null;
  candidato_origem: OrigemCandidatoImagem;
}

const textoOuNulo = (v: unknown) => v === null || typeof v === "string";

export function isReaquisicaoImagemPendente(value: unknown): value is ReaquisicaoImagemPendente {
  if (typeof value !== "object" || value === null) return false;
  const row = value as Record<string, unknown>;
  return (
    typeof row.evento_id === "string" &&
    typeof row.produto === "string" &&
    typeof row.cor_codigo === "string" &&
    textoOuNulo(row.lacoste_product_name) &&
    textoOuNulo(row.lacoste_color_label) &&
    typeof row.solicitado_em === "string" &&
    textoOuNulo(row.solicitado_por) &&
    typeof row.motivo === "string" &&
    textoOuNulo(row.candidato_id)
  );
}

export function isCandidatoImagemRejeitado(value: unknown): value is CandidatoImagemRejeitado {
  if (typeof value !== "object" || value === null) return false;
  const row = value as Record<string, unknown>;
  return (
    typeof row.candidato_id === "string" &&
    typeof row.produto === "string" &&
    typeof row.cor_codigo === "string" &&
    textoOuNulo(row.lacoste_product_name) &&
    textoOuNulo(row.lacoste_color_label) &&
    textoOuNulo(row.rejeitado_em) &&
    textoOuNulo(row.rejeitado_por) &&
    textoOuNulo(row.motivo) &&
    ORIGENS_CANDIDATO_IMAGEM.includes(row.candidato_origem as string)
  );
}

// get_produto_imagens_publicadas (Trello #10): ACTIVE published image files of
// one produto, one row per colour and slot. The browser builds the public URL
// from `storage_path`.
export type ProdutoImagemPublicadaSlot = "principal" | "secundaria";

export interface ProdutoImagemPublicada {
  cor_codigo: string;
  slot: ProdutoImagemPublicadaSlot;
  storage_path: string;
}

export function isProdutoImagemPublicada(value: unknown): value is ProdutoImagemPublicada {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  return (
    typeof candidate.cor_codigo === "string" &&
    candidate.cor_codigo.length > 0 &&
    (candidate.slot === "principal" || candidate.slot === "secundaria") &&
    typeof candidate.storage_path === "string" &&
    candidate.storage_path.length > 0
  );
}
