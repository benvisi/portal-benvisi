export const PIN_LENGTH = 4;
export const PIN_SHAKE_DURATION_MS = 400;
export const LOGIN_TRANSITION_MS = 180;
export const MOTION_FAST_MS = 180;

export const HAPTIC_TAP_MS = 10;
export const HAPTIC_SUCCESS_PATTERN = [30, 40, 30] as const;
export const HAPTIC_ERROR_PATTERN = [60, 40, 60] as const;

export const TOUCH_TARGET_MIN_PX = 44;
export const KEYPAD_BUTTON_MIN_PX = 64;

export const SESSION_STORAGE_KEY = "benvisi.session";
export const EMPLOYEES_QUERY_KEY = ["employees"] as const;
export const OBSERVADORES_QUERY_KEY = ["observadores"] as const;

export const MANAUS_TIMEZONE = "America/Manaus";
export const LOCALE_PT_BR = "pt-BR";

export const LOGIN_ERROR_MESSAGE = "PIN ou usuário incorreto. Tente novamente.";
export const VERIFYING_MESSAGE = "Validando PIN...";
export const SEARCH_PLACEHOLDER = "Buscar por nome...";

export const TERMS_VERSION = "2026.1";

export const TERMS_TITLE = "Termo de Ciência e Uso do Portal Benvisi";

export const TERMS_BODY_PARAGRAPHS = [
  "O Portal Benvisi é uma ferramenta interna de apoio às operações da empresa.",
  "As informações, registros e funcionalidades disponibilizados têm finalidade gerencial e operacional.",
  "O uso desta plataforma não substitui documentos formais, contratos de trabalho, políticas internas, controles legais ou quaisquer outros instrumentos oficiais da empresa.",
  "Ao prosseguir, declaro que li e compreendi as informações acima e estou ciente da finalidade gerencial e operacional do Portal Benvisi.",
] as const;

export const TERMS_FULL_TEXT = TERMS_BODY_PARAGRAPHS.join("\n\n");

export const TERMS_CHECKBOX_LABEL = "Li e declaro estar ciente das informações acima.";
export const TERMS_ACCEPT_BUTTON_LABEL = "Aceitar e continuar";
export const HOME_BUTTON_LABEL = "Início";
export const SIGN_OUT_BUTTON_LABEL = "Sair";
export const TERMS_LOADING_MESSAGE = "Verificando aceite do termo...";
export const TERMS_ACCEPT_ERROR_MESSAGE = "Não foi possível registrar seu aceite. Tente novamente.";
export const TERMS_STATUS_ERROR_MESSAGE =
  "Não foi possível verificar o termo de uso. Tente novamente.";

export const ADMINISTRATOR_CARGO = "Administrador";
export const MANAGER_CARGO = "Gerente";

export const DASHBOARD_WELCOME_MESSAGE = "Bem-vindo ao Portal Benvisi.";

export const SHIFT_START_TITLE = "Início de Turno";
export const SHIFT_START_DESCRIPTION = "Registre o início das suas atividades de hoje.";
export const SHIFT_START_BUTTON_LABEL = "Iniciar atividades";
export const SHIFT_START_SUCCESS_LABEL = "Atividades iniciadas";
export const SHIFT_START_ERROR_MESSAGE =
  "Não foi possível registrar o início das atividades. Tente novamente.";

export const MODULE_IN_PROGRESS_TITLE = "Funcionalidade em desenvolvimento";
export const MODULE_IN_PROGRESS_DESCRIPTION =
  "Esta área estará disponível em breve no Portal Benvisi.";
export const MODULE_IN_PROGRESS_ACK_LABEL = "Entendi";

export const SESSION_EXPIRED_MESSAGE = "Sua sessão expirou. Faça login novamente.";

// Observador role: shown in place of a mutation's normal error message
// whenever the server rejects the action with OBSERVADOR_SOMENTE_LEITURA
// (see src/lib/observador-error.ts) — Observador sessions can read
// everything but the server authoritatively blocks every mutation except
// sugerir_termo_busca.
export const OBSERVADOR_READONLY_MESSAGE = "Acesso somente para visualização.";

export const OBSERVER_CARGO = "Observador";

// Small accessibility MVP: larger-text preference. Deliberately plain
// PT-BR wording (no "escala tipográfica" / "font scaling" / "A11y") per
// the approved copy direction — the control must read clearly on its own
// without relying on the icon.
export const TEXT_SIZE_TOGGLE_LABEL = "Tamanho do texto";
export const TEXT_SIZE_PADRAO_LABEL = "Padrão";
export const TEXT_SIZE_GRANDE_LABEL = "Maior";
export const TEXT_SIZE_EXTRA_LABEL = "Extra grande";

export const ATENDIMENTO_PAGE_TITLE = "Atendimento";
export const VOLTAR_AO_PAINEL_LABEL = "Voltar ao painel";

export const LISTA_DA_VEZ_TITLE = "Lista da Vez";
export const LISTA_DA_VEZ_EMPTY_MESSAGE =
  "Ninguém na fila ainda hoje. Inicie as atividades para entrar na Lista da Vez.";
export const LISTA_DA_VEZ_VOCE_LABEL = "Você";

export const ATENDIMENTO_START_BUTTON_LABEL = "Iniciar atendimento";
export const ATENDIMENTO_COMPLETE_BUTTON_LABEL = "Concluir atendimento";
export const ATENDIMENTO_CANCEL_PROVISORIO_BUTTON_LABEL = "Cancelar início";
export const ATENDIMENTO_UNDO_LABEL = "Desfazer";
export const ATENDIMENTO_ATIVO_LABEL = "Atendimento em andamento";
export const ATENDIMENTO_PROVISORIO_LABEL = "Atendimento provisório";
export const ATENDIMENTO_PROVISORIO_DESCRIPTION =
  "Toque em cancelar caso tenha iniciado por engano.";

export const FORA_DE_ORDEM_CONFIRM_TITLE = "Você não é o próximo da Lista da Vez.";
export const FORA_DE_ORDEM_CONFIRM_DESCRIPTION = "Deseja iniciar este atendimento mesmo assim?";
export const FORA_DE_ORDEM_CONFIRM_ACCEPT_LABEL = "Iniciar atendimento";
export const FORA_DE_ORDEM_CONFIRM_CANCEL_LABEL = "Cancelar";
export const FORA_DE_ORDEM_BADGE_LABEL = "Fora da ordem";

export const ATENDIMENTO_GENERIC_ERROR_MESSAGE =
  "Não foi possível concluir a ação. Tente novamente.";
export const ATIVIDADES_NAO_INICIADAS_MESSAGE =
  "Você precisa iniciar as atividades do dia antes de começar um atendimento.";
export const ATENDIMENTO_ATIVO_EXISTENTE_MESSAGE = "Você já tem um atendimento em andamento.";
export const CONFIRMACAO_FORA_DE_ORDEM_NECESSARIA_MESSAGE =
  "Confirme o início fora da ordem da Lista da Vez.";
export const NENHUM_ATENDIMENTO_ATIVO_MESSAGE = "Não há atendimento ativo para esta ação.";
export const PRAZO_PROVISORIO_EXPIRADO_MESSAGE =
  "O prazo para cancelar este atendimento já passou.";

// Milestone 2D
export const ATENDIMENTO_PENDENTE_FECHAMENTO_MESSAGE =
  "Conclua seu atendimento pendente antes de iniciar um novo atendimento.";
export const NENHUM_ATENDIMENTO_PENDENTE_MESSAGE = "Não há atendimento pendente para esta ação.";

export const FECHAMENTO_STATUS_LABEL = "Finalizando";
export const FECHAMENTO_TITLE = "Finalizar atendimento";
export const FECHAMENTO_SUBTITLE = "Registre os clientes atendidos antes de concluir.";
export const FECHAMENTO_SUBMIT_LABEL = "Concluir atendimento";
export const VOLTAR_AO_ATENDIMENTO_LABEL = "Voltar ao atendimento";

// Milestone 2D: shown instead of FECHAMENTO_TITLE/FECHAMENTO_SUBTITLE when
// closing a previous-day pendente_fechamento Atendimento — deliberately
// neutral/operational ("workflow recovery", never "erro", "irregularidade",
// "falha", or "advertência" — section 25).
export const ATENDIMENTO_PENDENTE_TITLE = "Atendimento pendente de conclusão";
export const ATENDIMENTO_PENDENTE_SUBTITLE =
  "Finalize as informações deste atendimento antes de continuar.";

export function getAtendimentoPendenteDataLabel(dataFormatada: string): string {
  return `Atendimento iniciado em ${dataFormatada}.`;
}

export const CHECKLIST_TITLE = "Checklist de reposição";
export const CHECKLIST_SUBTITLE = "Confirme os três itens antes de concluir o atendimento.";
export const CHECKLIST_LOADING_MESSAGE = "Carregando checklist...";

export const FAREI_DEPOIS_LABEL = "Farei depois";
export const FAREI_DEPOIS_SUPPORT_TEXT = "Você poderá concluir este checklist depois.";

// Conclusão gerencial exception: only ever shown to a Gerente/Administrador
// completing another employee's Atendimento, when they can't personally
// confirm the remaining checklist items (e.g. the employee is unreachable).
export const CONCLUIR_SEM_VALIDAR_CHECKLIST_LABEL = "Concluir sem validar checklist";
export const CONCLUIR_SEM_VALIDAR_CHECKLIST_SUPPORT_TEXT =
  "Os itens não marcados ficam registrados como não validados pela gestão.";

export function getChecklistPendenciasCountLabel(count: number): string {
  return count === 1 ? "1 checklist pendente" : `${count} checklists pendentes`;
}

// Milestone 2C.2: the indicator this labels is now actionable everywhere it
// appears (tap/click opens the standalone completion flow), so the hint
// reflects that instead of the 2C.1 awareness-only framing.
export const CHECKLIST_PENDENCIAS_SUPPORT_TEXT = "Toque para concluir agora.";

export const CHECKLIST_AVULSO_TITLE = "Concluir checklist pendente";
export const CHECKLIST_AVULSO_SUBTITLE =
  "Complete o checklist operacional para concluir seus checklists pendentes.";
export const CHECKLIST_AVULSO_SUBMIT_LABEL = "Concluir checklist";

export function getChecklistAvulsoSuccessMessage(resolvedCount: number): string {
  return resolvedCount === 1
    ? "Checklist concluído."
    : `${resolvedCount} checklists pendentes foram resolvidos.`;
}

export const CLIENTE_CARD_TITLE = "Cliente";
export const ADICIONAR_CLIENTE_LABEL = "Adicionar cliente";
export const REMOVER_CLIENTE_LABEL = "Remover cliente";

export const OUTCOME_CONVERTIDO_LABEL = "Convertido";
export const OUTCOME_NAO_CONVERTIDO_LABEL = "Não convertido";

export const MOTIVO_LABEL = "Motivo";
export const MOTIVOS_LOADING_MESSAGE = "Carregando motivos...";
export const DETALHE_LABEL = "Detalhes";
export const DETALHE_PLACEHOLDER = "Adicione mais detalhes...";

export const FECHAMENTO_UNSAVED_CONFIRM_TITLE = "Descartar dados não salvos?";
export const FECHAMENTO_UNSAVED_CONFIRM_DESCRIPTION =
  "Você preencheu informações de clientes e/ou do checklist que ainda não foram salvas. Deseja realmente sair sem concluir?";
export const FECHAMENTO_UNSAVED_CONFIRM_ACCEPT_LABEL = "Sair sem salvar";
export const FECHAMENTO_UNSAVED_CONFIRM_CANCEL_LABEL = "Continuar preenchendo";

export const NENHUM_CLIENTE_INFORMADO_MESSAGE =
  "Registre pelo menos um cliente antes de concluir o atendimento.";
export const ATENDIMENTO_NAO_ESTA_FINALIZANDO_MESSAGE = "Este atendimento não está em finalização.";
export const MOTIVO_OBRIGATORIO_MESSAGE = "Selecione um motivo para cada cliente.";
export const MOTIVO_INVALIDO_MESSAGE =
  "Motivo inválido ou inativo. Atualize a página e tente novamente.";
export const DETALHE_OBRIGATORIO_MESSAGE = "Adicione detalhes para o motivo selecionado.";
export const CHECKLIST_INCOMPLETO_MESSAGE =
  "Complete os três itens do checklist antes de concluir o atendimento.";
export const CHECKLIST_INDISPONIVEL_MESSAGE =
  "Não foi possível carregar o checklist. Atualize a página e tente novamente.";
export const ADIAMENTO_NAO_PERMITIDO_MESSAGE =
  "Não é mais possível adiar o checklist. Complete-o para concluir o atendimento.";
export const SEM_PERMISSAO_POLITICA_MESSAGE =
  "Você não tem permissão para alterar a política do checklist.";
export const POLITICA_INVALIDA_MESSAGE = "Política de checklist inválida.";
export const SEM_CHECKLIST_PENDENTE_MESSAGE = "Não há checklist pendente no momento.";
export const ATENDIMENTO_ATIVO_IMPEDE_CHECKLIST_AVULSO_MESSAGE =
  "Conclua seu atendimento atual antes de concluir o checklist pendente.";

export const FUNCIONARIO_ALVO_INVALIDO_MESSAGE =
  "Não foi possível identificar esse colaborador. Atualize a página e tente novamente.";
export const FUNCIONARIO_ALVO_INDISPONIVEL_MESSAGE =
  "Esse colaborador não está mais disponível na Lista da Vez.";
export const SEM_PERMISSAO_CANCELAR_MESSAGE =
  "Você não tem permissão para cancelar este atendimento.";

// Conclusão gerencial: Gerente/Administrador concluindo o atendimento de
// outro colaborador (ex.: colaborador perdeu acesso ao Portal durante o
// atendimento).
export const CONCLUIR_GERENCIAL_LABEL = "Concluir atendimento";
export const CANCELAR_GERENCIAL_LABEL = "Cancelar";
export const SEM_PERMISSAO_CONCLUIR_GERENCIAL_MESSAGE =
  "Você não tem permissão para concluir este atendimento.";

export function getConcluirGerencialAriaLabel(nome: string): string {
  return `Concluir atendimento de ${nome}`;
}

export function getConcluirGerencialConfirmTitle(nome: string): string {
  return `Concluir atendimento de ${nome}?`;
}

export function getConcluirGerencialConfirmDescription(nome: string): string {
  return `Você preencherá as informações do atendimento em nome de ${nome}.`;
}

export function getFinalizandoEmNomeDeLabel(nome: string): string {
  return `Finalizando em nome de ${nome}`;
}

// Card #36 — Atendimento: resumo dos atendimentos de hoje. Store-wide,
// read-only, strictly "hoje" (see src/lib/atendimentoResumoHoje.ts).
export const ATENDIMENTO_RESUMO_HOJE_TITLE = "Atendimentos de hoje";
export const ATENDIMENTO_RESUMO_HOJE_EMPTY_MESSAGE = "Nenhum atendimento concluído hoje.";
export const ATENDIMENTO_RESUMO_HOJE_LOADING_MESSAGE = "Carregando resumo de hoje...";
export const ATENDIMENTO_RESUMO_HOJE_POR_VENDEDOR_LABEL = "Por vendedor";
export const ATENDIMENTO_RESUMO_HOJE_POR_ATENDIMENTO_LABEL = "Por atendimento";
export const ATENDIMENTO_RESUMO_HOJE_POR_ATENDIMENTO_VAZIO_MESSAGE =
  "Nenhum atendimento concluído hoje.";

export function getAtendimentoResumoHojeHeadline(
  atendimentos: number,
  convertidos: number,
  conversaoPercentual: number | null,
): string {
  const atendimentosLabel = atendimentos === 1 ? "atendimento" : "atendimentos";
  const convertidosLabel = convertidos === 1 ? "convertido" : "convertidos";
  const base = `${atendimentos} ${atendimentosLabel} · ${convertidos} ${convertidosLabel}`;
  return conversaoPercentual === null ? base : `${base} · ${conversaoPercentual}% conversão`;
}

export function getAtendimentoResumoHojeResultadosLabel(
  total: number,
  convertidos: number,
): string {
  const convertidosLabel = convertidos === 1 ? "convertido" : "convertidos";
  return `${total} resultados · ${convertidos} ${convertidosLabel}`;
}

export const SAIR_LISTA_DA_VEZ_LABEL = "Sair da Lista da Vez";
export const ENTRAR_LISTA_DA_VEZ_LABEL = "Entrar na Lista da Vez";
export const LISTA_DA_VEZ_FORA_TITLE = "Você está fora da Lista da Vez.";
export const LISTA_DA_VEZ_FORA_DESCRIPTION = "Entre novamente para voltar à fila.";
export const REMOVER_LISTA_DA_VEZ_ACCEPT_LABEL = "Remover";

export const JA_FORA_DA_LISTA_MESSAGE = "Você já está fora da Lista da Vez.";
export const JA_NA_LISTA_MESSAGE = "Você já está na Lista da Vez.";
export const EM_ATENDIMENTO_NAO_PODE_SAIR_MESSAGE =
  "Conclua seu atendimento antes de sair da Lista da Vez.";
export const FUNCIONARIO_EM_ATENDIMENTO_MESSAGE =
  "Este funcionário está em atendimento e não pode ser removido da Lista da Vez.";
export const SEM_PERMISSAO_REMOVER_MESSAGE =
  "Você não tem permissão para remover este colaborador da Lista da Vez.";

// Epic 2 Stabilization: defense-in-depth backend rejection for
// entrar_lista_da_vez when called as Administrador — the frontend already
// never shows this action to an Administrador, so this message should not
// normally be user-visible in practice.
export const SEM_PARTICIPACAO_ADMINISTRADOR_MESSAGE =
  "Administradores não participam pessoalmente da Lista da Vez.";

export function getRemoverConfirmTitle(nome: string): string {
  return `Remover ${nome} da Lista da Vez?`;
}

export function getRemoverAriaLabel(nome: string): string {
  return `Remover ${nome} da Lista da Vez`;
}

export const INICIAR_PARA_LABEL = "Iniciar atendimento para";
export const INICIADO_POR_PREFIX = "Iniciado por";

export const DELEGATE_CONFIRM_ACCEPT_LABEL = "Iniciar atendimento";
export const DELEGATE_CONFIRM_CANCEL_LABEL = "Cancelar";

export function getDelegateInOrderConfirmTitle(nome: string): string {
  return `Iniciar atendimento para ${nome}?`;
}

export function getDelegateInOrderConfirmDescription(nome: string): string {
  return `O atendimento será iniciado em nome de ${nome}, não em seu nome.`;
}

export function getDelegateForaDeOrdemConfirmTitle(nome: string): string {
  return `${nome} não está na vez.`;
}

export function getDelegateForaDeOrdemConfirmDescription(nome: string): string {
  return `Deseja iniciar o atendimento para ${nome} mesmo assim?`;
}

export function getIniciarParaAriaLabel(nome: string): string {
  return `${INICIAR_PARA_LABEL} ${nome}`;
}

export function getUndoButtonLabel(secondsLeft: number): string {
  return `${ATENDIMENTO_UNDO_LABEL} · ${secondsLeft}s`;
}

export const ADMINISTRATIVO_PAGE_TITLE = "Administrativo";
export const ADMINISTRATIVO_PAGE_SUBTITLE = "Escolha o módulo que deseja administrar.";

// Administrativo → Atendimento (currently just Política do Checklist). A
// distinct module from the employee-facing Atendimento/Lista da Vez route —
// same Portuguese word, different page, so it gets its own constants rather
// than reusing ATENDIMENTO_PAGE_TITLE.
export const ADMINISTRATIVO_ATENDIMENTO_TITLE = "Atendimento";
export const ADMINISTRATIVO_ATENDIMENTO_CARD_DESCRIPTION =
  "Configurações de checklist e atendimento.";

// Epic 3, Milestone 3A: Conhecimento & Cultura module foundation.
export const CONHECIMENTO_CULTURA_TITLE = "Conhecimento & Cultura";
export const CONHECIMENTO_CULTURA_DASHBOARD_SUBTITLE =
  "Princípios, produtos e formas de trabalhar.";
export const CONHECIMENTO_CULTURA_PAGE_SUBTITLE =
  "Conteúdos para reforçar conhecimento e cultura no seu dia a dia, sem tirar o foco do atendimento.";
export const VOLTAR_A_CONHECIMENTO_CULTURA_LABEL = "Voltar a Conhecimento & Cultura";

export const NOSSOS_PRINCIPIOS_TITLE = "Nossos Princípios";
export const NOSSOS_PRINCIPIOS_CARD_DESCRIPTION =
  "Os valores e comportamentos que orientam a forma como trabalhamos, atendemos e tomamos decisões.";
export const NOSSOS_PRINCIPIOS_PAGE_SUBTITLE =
  "Os comportamentos e valores que orientam a forma como trabalhamos, atendemos nossos clientes e tomamos decisões.";

export const ATRIBUTOS_PESSOAIS_LABEL = "Atributos pessoais";
export const VALORES_CULTURAIS_LABEL = "Valores culturais";

// Footwear UK/BR size conversion (20260925): a direct card/page at the
// Conhecimento & Cultura hub level (not a "Produtos" submenu — there is no
// second product-reference item yet to justify that extra navigation
// level). Reads the same shared mapping as Consulta de Estoque.
export const TAMANHOS_CALCADOS_TITLE = "Tamanhos de calçados";
export const TAMANHOS_CALCADOS_CARD_DESCRIPTION =
  "Tabela de conversão de numeração de calçados do padrão UK (Linx) para o padrão BR.";
export const TAMANHOS_CALCADOS_PAGE_SUBTITLE =
  "Consulte a numeração equivalente em BR para os tamanhos de calçados registrados em UK.";
export const TAMANHOS_CALCADOS_INFANTIL_AVISO =
  "Conversão disponível apenas para os tamanhos abaixo; os demais ainda não têm equivalência BR definida.";
export const TAMANHOS_CALCADOS_DISCLAIMER =
  "Observação: a conversão de tamanhos pode variar conforme o modelo do calçado.";

// Epic 4, Milestone 4A/4B: Operações module foundation.
export const OPERACOES_TITLE = "Operações";
export const OPERACOES_DASHBOARD_SUBTITLE =
  "Acesse procedimentos e atividades operacionais da loja.";
export const OPERACOES_PAGE_SUBTITLE =
  "Recursos e procedimentos de apoio ao trabalho no dia a dia da loja.";
export const VOLTAR_A_OPERACOES_LABEL = "Voltar a Operações";

export const LINKS_IMPORTANTES_TITLE = "Links Importantes";
export const LINKS_IMPORTANTES_CARD_DESCRIPTION =
  "Acesso rápido a canais e ferramentas externas aprovadas.";
export const LINKS_IMPORTANTES_PAGE_SUBTITLE =
  "Canais e ferramentas externas aprovadas pela empresa.";
export const EXTERNAL_LINK_INDICATOR_LABEL = "Abre em uma página externa";
export const APP_STORE_LABEL = "App Store";
export const GOOGLE_PLAY_LABEL = "Google Play";

export const MENSAGENS_WHATSAPP_TITLE = "Mensagens para WhatsApp";
export const MENSAGENS_WHATSAPP_CARD_DESCRIPTION = "Modelos prontos para agilizar o atendimento.";
export const MENSAGENS_WHATSAPP_PAGE_SUBTITLE =
  "Modelos aprovados para agilizar o atendimento ao cliente pelo WhatsApp. Toque em uma situação para ver a mensagem e copiar.";
export const COPIAR_MENSAGEM_LABEL = "Copiar mensagem";
export const MENSAGEM_COPIADA_LABEL = "Mensagem copiada.";
export const MENSAGEM_COPIA_ERRO_MESSAGE =
  "Não foi possível copiar automaticamente. Selecione o texto acima para copiar manualmente.";

// Milestone 4C.1: Escala V1 (Hoje / Semana / Mês).
export const ESCALA_TITLE = "Escala";
export const ESCALA_CARD_DESCRIPTION = "Confira os horários da equipe e a sua escala pessoal.";
export const ESCALA_PAGE_SUBTITLE =
  "Horários da equipe, sempre a partir da última escala publicada.";

// The "Dia" tab shows one selected day (any date, not just today) — the
// separate "Hoje" quick-jump button (ESCALA_HOJE_LABEL) returns to today.
export const ESCALA_TAB_DIA_LABEL = "Dia";
export const ESCALA_TAB_SEMANA_LABEL = "Semana";
export const ESCALA_TAB_MES_LABEL = "Mês";

export const ESCALA_SECAO_LABELS: Record<
  "manha" | "intermediario" | "tarde" | "folga" | "ferias" | "feriado" | "a_confirmar",
  string
> = {
  manha: "Manhã",
  intermediario: "Intermediário",
  tarde: "Tarde",
  folga: "Folga",
  ferias: "Férias",
  feriado: "Feriado",
  a_confirmar: "A confirmar",
};

export const ESCALA_A_CONFIRMAR_SUPPORT_TEXT = "Verifique com a administração.";
export const ESCALA_VOCE_LABEL = "Você";

export const ESCALA_DIA_ANTERIOR_LABEL = "Dia anterior";
export const ESCALA_PROXIMO_DIA_LABEL = "Próximo dia";
export const ESCALA_HOJE_LABEL = "Hoje";
export const ESCALA_MES_ANTERIOR_LABEL = "Mês anterior";
export const ESCALA_PROXIMO_MES_LABEL = "Próximo mês";

export const MINHA_ESCALA_TITLE = "Minha Escala";

export const ESCALA_CARREGANDO_MESSAGE = "Carregando escala...";
export const ESCALA_ERRO_MESSAGE = "Não foi possível carregar a escala. Tente novamente.";
export const ESCALA_MES_NAO_DISPONIVEL_MESSAGE = "Este mês ainda não foi publicado.";
// Milestone 4C.2 QA fix: distinct from ESCALA_ERRO_MESSAGE — a month with no
// active publication is not a technical failure, so Hoje/Semana must never
// show the "Tente novamente" error copy for it.
export const ESCALA_NAO_PUBLICADA_MESSAGE = "Esta escala ainda não foi publicada.";

// V1.1 — Admin Escala upload/publish workflow (Administrativo → Escala).
export const ESCALA_ADMIN_TITLE = "Escala";
export const ESCALA_ADMIN_CARD_DESCRIPTION = "Envie a planilha do mês e publique a escala.";
export const ESCALA_ADMIN_TAB_ENVIAR_LABEL = "Enviar escala";
export const ESCALA_ADMIN_TAB_HISTORICO_LABEL = "Histórico";

export const ESCALA_ADMIN_ESCOLHER_ARQUIVO_LABEL = "Escolher arquivo .xlsx";
export const ESCALA_ADMIN_ARQUIVO_SELECIONADO_PREFIX = "Arquivo selecionado";
export const ESCALA_ADMIN_TROCAR_ARQUIVO_LABEL = "Escolher outro arquivo";
export const ESCALA_ADMIN_PROCESSANDO_MESSAGE = "Lendo e validando a planilha...";
export const ESCALA_ADMIN_PUBLICANDO_LABEL = "Publicando...";

export const ESCALA_ADMIN_ESCALAS_ENCONTRADAS_LABEL = "Escalas encontradas";
export const ESCALA_ADMIN_MES_A_PUBLICAR_LABEL = "Mês a publicar";
export const ESCALA_ADMIN_NENHUMA_ESCALA_ENCONTRADA_MESSAGE =
  "Nenhuma aba de escala reconhecida foi encontrada neste arquivo.";
export const ESCALA_ADMIN_SELECIONE_MES_MESSAGE =
  "Mais de uma escala válida foi encontrada neste arquivo. Selecione o mês que deseja publicar.";
export const ESCALA_ADMIN_ARQUIVO_INVALIDO_MESSAGE =
  "Não foi possível ler este arquivo. Verifique se é um .xlsx válido.";

export function getEscalaAdminProntaTitle(mesRotulo: string): string {
  return `Escala de ${mesRotulo} pronta para publicação`;
}
export function getEscalaAdminRevisaoTitle(mesRotulo: string): string {
  return `Atualização da escala de ${mesRotulo}`;
}
export function getEscalaAdminAlteracoesLabel(quantidade: number): string {
  return quantidade === 1
    ? "1 alteração em relação à escala publicada."
    : `${quantidade} alterações em relação à escala publicada.`;
}
export function getEscalaAdminAvisoLabel(quantidade: number): string {
  return quantidade === 1 ? "1 aviso" : `${quantidade} avisos`;
}
export const ESCALA_ADMIN_NENHUM_PROBLEMA_MESSAGE = "Nenhum problema encontrado.";
export const ESCALA_ADMIN_VER_ALTERACOES_LABEL = "Ver alterações";
export const ESCALA_ADMIN_OCULTAR_ALTERACOES_LABEL = "Ocultar alterações";
export const ESCALA_ADMIN_PUBLICAR_LABEL = "Publicar escala";
export const ESCALA_ADMIN_PUBLICAR_MESMO_ASSIM_LABEL = "Publicar mesmo assim";

export const ESCALA_ADMIN_SEM_ALTERACOES_TITLE = "Esta escala já está publicada.";
export const ESCALA_ADMIN_SEM_ALTERACOES_MESSAGE =
  "Nenhuma alteração foi encontrada em relação à versão atual.";

export const ESCALA_ADMIN_BLOQUEIOS_TITLE = "Não é possível publicar esta planilha";
export const ESCALA_ADMIN_CORRIJA_E_REENVIE_MESSAGE = "Corrija a planilha e envie novamente.";

export const ESCALA_ADMIN_SUCESSO_TITLE = "Escala publicada.";
export const ESCALA_ADMIN_SUCESSO_MESSAGE = "A nova escala já está disponível para a equipe.";
export const ESCALA_ADMIN_ENVIAR_OUTRA_LABEL = "Enviar outra escala";

export const ESCALA_ADMIN_ERRO_MESSAGE = "Não foi possível processar a planilha. Tente novamente.";

export const ESCALA_ADMIN_DIFF_STATUS_LABELS: Record<"trabalho" | "folga" | "ferias", string> = {
  trabalho: "",
  folga: "Folga",
  ferias: "Férias",
};
export const ESCALA_ADMIN_DIFF_A_CONFIRMAR_LABEL = "A confirmar";
export const ESCALA_ADMIN_DIFF_SETA = "→";

export const ESCALA_ADMIN_HISTORICO_VAZIO_MESSAGE = "Nenhuma escala publicada ainda.";
export const ESCALA_ADMIN_HISTORICO_ERRO_MESSAGE =
  "Não foi possível carregar o histórico de publicações. Tente novamente.";
export const ESCALA_ADMIN_HISTORICO_ATIVA_LABEL = "Ativa";
export const ESCALA_ADMIN_HISTORICO_SUBSTITUIDA_LABEL = "Substituída";
export function getEscalaAdminVersaoLabel(versao: number): string {
  return `v${versao}`;
}
export function getEscalaAdminPublicadoPorLabel(nome: string): string {
  return `Publicado por ${nome}`;
}

// Epic 4, Milestone 4D: Operações → Contagem de Embalagens V1.
export const CONTAGEM_EMBALAGENS_TITLE = "Contagem de Embalagens";
export const CONTAGEM_EMBALAGENS_CARD_DESCRIPTION =
  "Registre a contagem física de sacolas e embalagens da loja.";
export const CONTAGEM_EMBALAGENS_PAGE_SUBTITLE =
  "Conte os pacotes fechados e as unidades avulsas de cada item e envie para a administração.";

export const CONTAGEM_TAB_NOVA_LABEL = "Nova contagem";
export const CONTAGEM_TAB_PENDENTES_LABEL = "Pendentes";
export const CONTAGEM_TAB_HISTORICO_LABEL = "Histórico";

export const CONTAGEM_PACOTES_FECHADOS_LABEL = "Pacotes fechados";
export const CONTAGEM_UNIDADES_AVULSAS_LABEL = "Unidades avulsas (opcional)";
export const CONTAGEM_TOTAL_LABEL = "Total";
export const CONTAGEM_OBSERVACAO_LABEL = "Observação";
export const CONTAGEM_OBSERVACAO_PLACEHOLDER =
  "Opcional. Ex.: pacote já estava aberto; contei 23 unidades.";
export const CONTAGEM_OBSERVACAO_HINT = "Opcional.";
export const CONTAGEM_SUBMIT_LABEL = "Enviar contagem";
export const CONTAGEM_ENVIANDO_LABEL = "Enviando...";
export const CONTAGEM_NOVA_CONTAGEM_LABEL = "Nova contagem";

export const CONTAGEM_CARREGANDO_MESSAGE = "Carregando itens...";
export const CONTAGEM_CATALOGO_ERRO_MESSAGE =
  "Não foi possível carregar os itens da contagem. Tente novamente.";
export const CONTAGEM_ENVIO_ERRO_MESSAGE = "Não foi possível enviar a contagem. Tente novamente.";

// Milestone 4D.1 — draft resume.
export function getContagemIniciadaDescription(nome: string, dataHora: string): string {
  return `Contagem iniciada por ${nome} em ${dataHora}. Continue de onde parou.`;
}

// Explicit "Salvar" action (replaces an earlier autosave attempt that
// proved unreliable across steady field-to-field data entry).
export const CONTAGEM_SALVAR_LABEL = "Salvar";
export const CONTAGEM_SALVANDO_LABEL = "Salvando...";
export const CONTAGEM_PROGRESSO_SALVO_LABEL = "Progresso salvo";
export const CONTAGEM_SALVAR_ERRO_MESSAGE = "Não foi possível salvar o progresso. Tente novamente.";

export const CONTAGEM_CANCELAR_LABEL = "Cancelar contagem";
export const CONTAGEM_CANCELAR_CONFIRM_TITLE = "Cancelar esta contagem?";
export const CONTAGEM_CANCELAR_CONFIRM_DESCRIPTION =
  "O progresso contado até agora será perdido. Esta ação não pode ser desfeita.";
export const CONTAGEM_CANCELAR_CONFIRM_CANCEL_LABEL = "Continuar contagem";
export const CONTAGEM_CANCELAR_CONFIRM_ACCEPT_LABEL = "Sim, cancelar contagem";
export const CONTAGEM_CANCELANDO_LABEL = "Cancelando...";
export const CONTAGEM_CANCELAR_ERRO_MESSAGE =
  "Não foi possível cancelar a contagem. Tente novamente.";

// Unit suffix for the live and recorded totals ("217 un.").
export const CONTAGEM_UNIDADE_SUFFIX = "un.";

// Shown after a submit attempt with missing required package fields. The
// count is filled in by the caller; only the missing rows are then
// visually flagged (never aggressive red while the employee is still
// working through the form).
export function getContagemItensFaltandoMessage(count: number): string {
  return count === 1
    ? "1 item ainda precisa ser informado."
    : `${count} itens ainda precisam ser informados.`;
}

export const CONTAGEM_ENVIADA_TITLE = "Contagem enviada";
export function getContagemEnviadaDescription(apelido: string, dataHora: string): string {
  return `Registrada em nome de ${apelido} em ${dataHora}. A administração fará a revisão.`;
}

export const CONTAGEM_STATUS_PENDENTE_LABEL = "Pendente de revisão";
export const CONTAGEM_STATUS_REVISADA_LABEL = "Revisada";
export const CONTAGEM_PREENCHIDO_POR_PREFIX = "Preenchido por";
export const CONTAGEM_REVISADO_POR_PREFIX = "Revisada por";

export const CONTAGEM_PENDENTES_VAZIO_MESSAGE = "Nenhuma contagem pendente de revisão.";
export const CONTAGEM_HISTORICO_VAZIO_MESSAGE = "Nenhuma contagem revisada ainda.";
export const CONTAGEM_LISTA_ERRO_MESSAGE =
  "Não foi possível carregar as contagens. Tente novamente.";
export const CONTAGEM_DETALHE_ERRO_MESSAGE =
  "Não foi possível carregar os detalhes desta contagem. Tente novamente.";

export const CONTAGEM_ABRIR_DETALHE_LABEL = "Ver detalhes da contagem";
export const CONTAGEM_VOLTAR_LISTA_LABEL = "Voltar à lista";
export const CONTAGEM_MARCAR_REVISADA_LABEL = "Marcar como revisada";
export const CONTAGEM_MARCANDO_REVISADA_LABEL = "Marcando...";
export const CONTAGEM_MARCAR_REVISADA_ERRO_MESSAGE =
  "Não foi possível marcar como revisada. Tente novamente.";
export const CONTAGEM_JA_REVISADA_MESSAGE = "Esta contagem já foi revisada.";

export const CONTAGEM_COL_ITEM_LABEL = "Item";
export const CONTAGEM_COL_PACOTES_LABEL = "Pacotes";
export const CONTAGEM_COL_AVULSAS_LABEL = "Avulsas";
export const CONTAGEM_COL_TOTAL_LABEL = "Total";

// Plain item count for the pending/history cards — deliberately NOT a
// cross-category unit total (summing heterogeneous packaging items is not
// operationally meaningful). Per-item totals are kept in the detail view.
export function getContagemItensContadosLabel(count: number): string {
  return count === 1 ? "1 item contado" : `${count} itens contados`;
}

// Epic 4, Milestone 4E: Consulta de Estoque UI V1 — a dedicated Dashboard
// module (not part of Operações), available to every authenticated active
// employee (no "Iniciar atividades" gate).
export const CONSULTA_ESTOQUE_TITLE = "Consulta de Estoque";
export const CONSULTA_ESTOQUE_DASHBOARD_DESCRIPTION =
  "Consulte a disponibilidade de produtos e tamanhos.";
// Termos de busca V1: the search understands codes AND natural vocabulary
// (description, line, colour family/name, approved Benvisi terms), so the
// copy invites both.
// Barcode Slice 2: the camera sentence shows only where the camera button
// does (touch devices).
export const CONSULTA_ESTOQUE_PAGE_SUBTITLE =
  "Busque pela referência, código de barras, descrição, cor ou característica do produto.";
export const CONSULTA_ESTOQUE_PAGE_SUBTITLE_CAMERA =
  "Busque pela referência, código de barras, descrição, cor ou característica do produto. Você também pode escanear a etiqueta pela câmera.";

export const ESTOQUE_BUSCA_PLACEHOLDER = "Buscar produto (ex.: PH4012, polo azul)...";
export const ESTOQUE_BUSCA_MIN_CHARS = 2;
export const ESTOQUE_BUSCA_DEBOUNCE_MS = 250;
export const ESTOQUE_BUSCA_MAX_SUGESTOES = 8;

export const ESTOQUE_BUSCA_CARREGANDO_MESSAGE = "Buscando produtos...";
export const ESTOQUE_BUSCA_VAZIO_MESSAGE = "Nenhum produto encontrado.";
export const ESTOQUE_BUSCA_ERRO_MESSAGE = "Não foi possível buscar agora. Tente novamente.";
export const ESTOQUE_BUSCA_DICA_MESSAGE = "Digite ao menos 2 caracteres para buscar.";

export function getEstoqueCoresDisponiveisLabel(total: number): string {
  return total === 1 ? "1 cor" : `${total} cores`;
}

export const ESTOQUE_PRODUTO_CARREGANDO_MESSAGE = "Carregando produto...";
export const ESTOQUE_PRODUTO_ERRO_MESSAGE =
  "Não foi possível carregar este produto. Tente novamente.";
export const ESTOQUE_PRODUTO_NAO_ENCONTRADO_MESSAGE = "Produto não encontrado no estoque atual.";
export const ESTOQUE_SEM_SNAPSHOT_MESSAGE =
  "O estoque ainda não foi sincronizado. Tente novamente mais tarde.";
export const ESTOQUE_FRESHNESS_ERRO_MESSAGE =
  "Não foi possível verificar o estoque agora. Tente novamente.";

export const ESTOQUE_COR_COLUNA_LABEL = "Cor";
export const ESTOQUE_COR_NAO_MAPEADA_LABEL = "Cor não mapeada";

// Footwear UK/BR size conversion (20260925): for footwear matrices only,
// two header rows replace the single size-header row — UK (Linx/source
// sizing, normalized for display only) and BR (the Brazilian consumer-size
// equivalent, from the shared src/lib/conversaoTamanhoCalcado mapping). A
// size with no supplied BR mapping shows ESTOQUE_TAMANHO_BR_AUSENTE_LABEL,
// never an invented conversion. Non-footwear matrices are unaffected.
export const ESTOQUE_TAMANHO_UK_LABEL = "UK";
export const ESTOQUE_TAMANHO_BR_LABEL = "BR";
export const ESTOQUE_TAMANHO_BR_AUSENTE_LABEL = "—";

// Price V1 — employee-facing label is deliberately just "Preço", never the
// internal Linx/pricing terminology (R3, tabela de preço, PRECO1, "preço
// cheio oficial"). ESTOQUE_PRECO_AUSENTE_LABEL is shown when a produto/cor
// has no matching R3 price — never a manufactured "R$ 0".
export const ESTOQUE_PRECO_COLUNA_LABEL = "Preço";
export const ESTOQUE_PRECO_AUSENTE_LABEL = "—";

// "Estoque atualizado em DD/MM/YYYY às HH:mm" — full Manaus date + time of
// the latest successful complete inventory sync.
export function getEstoqueAtualizadoLabel(dataHora: string): string {
  return `Estoque atualizado em ${dataHora}`;
}
// The separate freshness line ("Estoque atualizado em DD/MM/YYYY às HH:mm")
// already communicates that inventory is periodically synced, so this
// reminder is intentionally just the physical-check advice (locked wording,
// Consulta de Estoque V1).
export const ESTOQUE_LEMBRETE_OPERACIONAL_MESSAGE =
  "Para quantidades baixas, confirme a disponibilidade física.";

// Barcode Slice 2 — exact barcode entry (keyboard / USB scanner / camera).
export const ESTOQUE_CODIGO_BARRA_CARREGANDO_MESSAGE = "Consultando código de barras...";
export const ESTOQUE_CODIGO_BARRA_ERRO_MESSAGE =
  "Não foi possível consultar o código de barras. Tente novamente.";
export const ESTOQUE_CODIGO_BARRA_NAO_ENCONTRADO_MESSAGE = "Código de barras não encontrado";
export const ESTOQUE_CODIGO_BARRA_NAO_ENCONTRADO_DICA =
  "Confira o código ou busque pela referência do produto.";
export const ESTOQUE_PRODUTO_SEM_ESTOQUE_MESSAGE = "Produto sem estoque";
export const ESTOQUE_VER_OUTRAS_CORES_LABEL = "Ver outras cores disponíveis";
export const ESTOQUE_ESCOPO_COR_ARIA_LABEL = "Cores exibidas";
export const ESTOQUE_ESCOPO_ESTA_COR_LABEL = "Esta cor";
export const ESTOQUE_ESCOPO_TODAS_CORES_LABEL = "Todas as cores";

export function getEstoqueTamanhoDisponivelLabel(tamanho: string, quantidade: number): string {
  return `Tamanho ${tamanho}: ${quantidade === 1 ? "1 peça" : `${quantidade} peças`} em estoque`;
}
export function getEstoqueTamanhoEsgotadoLabel(tamanho: string): string {
  return `Tamanho ${tamanho} esgotado nesta cor`;
}
export const ESTOQUE_COR_ESGOTADA_MESSAGE = "Esta cor está esgotada";
export function getEstoqueOutrasCoresLabel(total: number): string {
  return total === 1 ? "1 outra cor disponível" : `${total} outras cores disponíveis`;
}

// Camera scanner (mobile/tablet only).
export const ESTOQUE_ESCANEAR_LABEL = "Escanear código de barras";
export const ESTOQUE_ESCANEAR_TITULO = "Escanear código de barras";
export const ESTOQUE_ESCANEAR_INSTRUCAO = "Aponte a câmera para o código de barras da etiqueta.";
export const ESTOQUE_ESCANEAR_INICIANDO_MESSAGE = "Abrindo a câmera...";
export const ESTOQUE_ESCANEAR_CANCELAR_LABEL = "Cancelar";
export const ESTOQUE_ESCANEAR_DIGITAR_LABEL = "Digitar código";
export const ESTOQUE_ESCANEAR_TENTAR_NOVAMENTE_LABEL = "Tentar novamente";
export const ESTOQUE_ESCANEAR_PERMISSAO_NEGADA_MESSAGE =
  "Permissão da câmera negada. Libere o acesso à câmera nas configurações do navegador ou digite o código.";
export const ESTOQUE_ESCANEAR_SEM_CAMERA_MESSAGE =
  "Nenhuma câmera encontrada neste aparelho. Digite o código de barras.";
export const ESTOQUE_ESCANEAR_NAO_SUPORTADO_MESSAGE =
  "Este navegador não permite ler códigos pela câmera. Digite o código de barras.";
export const ESTOQUE_ESCANEAR_FALHA_MESSAGE =
  "Não foi possível usar a câmera agora. Tente novamente ou digite o código.";
export const ESTOQUE_ESCANEAR_LEITURA_FALHOU_MESSAGE =
  "Não foi possível ler o código. Aproxime a etiqueta, melhore a iluminação ou digite o código.";

export const CHECKLIST_POLICY_SECTION_TITLE = "Política do Checklist";
export const CHECKLIST_POLICY_SECTION_SUBTITLE =
  "Defina se o checklist de reposição é obrigatório ou se pode ser concluído depois.";
export const CHECKLIST_POLICY_LOADING_MESSAGE = "Carregando política...";

export const CHECKLIST_POLICY_REQUIRED_LABEL = "Obrigatório";
export const CHECKLIST_POLICY_REQUIRED_DESCRIPTION =
  "O checklist precisa ser concluído antes de finalizar o atendimento.";
export const CHECKLIST_POLICY_DEFER_ALLOWED_LABEL = "Permitir fazer depois";
export const CHECKLIST_POLICY_DEFER_ALLOWED_DESCRIPTION =
  "O funcionário pode finalizar o atendimento e concluir o checklist posteriormente.";
export const CHECKLIST_POLICY_PERIODIC_LABEL = "Verificação periódica";
export const CHECKLIST_POLICY_PERIODIC_DESCRIPTION =
  "O sistema exige o checklist em alguns atendimentos para manter a rotina de verificação sem torná-la obrigatória em todos.";

// Milestone 2C.3: shown on the closing screen only when this specific
// Atendimento was selected as mandatory under periodic_verification —
// deliberately neutral/operational, never implying random selection or
// audit/surveillance framing.
export const CHECKLIST_OBRIGATORIO_PERIODICO_MESSAGE =
  "Neste atendimento, conclua o checklist antes de finalizar.";

export const CHECKLIST_POLICY_CONFIRM_TITLE = "Alterar política do checklist?";
export const CHECKLIST_POLICY_CONFIRM_ACCEPT_LABEL = "Confirmar";
export const CHECKLIST_POLICY_CONFIRM_CANCEL_LABEL = "Cancelar";

export function getChecklistPolicyConfirmDescription(policyLabel: string): string {
  return `A política do checklist será alterada para "${policyLabel}".`;
}

// -----------------------------------------------------------------------------
// Consulta de Estoque — Termos de busca V1. Employee-facing vocabulary is
// "termos de busca"; the internal status names (pendente/aprovado/...) never
// leak into copy.
// -----------------------------------------------------------------------------
export const TERMOS_BUSCA_TITLE = "Termos de busca";
export const TERMOS_BUSCA_SECAO_LABEL = "Termos de busca";
export const TERMOS_BUSCA_NENHUM_APROVADO_MESSAGE = "Nenhum termo cadastrado para este produto.";
export const TERMOS_BUSCA_ERRO_CARREGAR_MESSAGE = "Não foi possível carregar os termos de busca.";
export const TERMOS_BUSCA_MINHA_PENDENTE_PREFIX = "Sua sugestão pendente:";

export const TERMOS_BUSCA_SUGERIR_LABEL = "Sugerir termo de busca";
export const TERMOS_BUSCA_SUGERIR_GUIA_MESSAGE =
  "Sugira uma característica objetiva que ajude a encontrar este produto, como “canelada”, “gola alta” ou “logo grande”. Evite opiniões como “bonita” ou “elegante”, e informações que já aparecem na consulta, como cor, tamanho ou código.";
export const TERMOS_BUSCA_SUGERIR_PLACEHOLDER = "Ex.: manga longa";
export const TERMOS_BUSCA_SUGERIR_ENVIAR_LABEL = "Enviar sugestão";
export const TERMOS_BUSCA_SUGERIR_ENVIANDO_LABEL = "Enviando...";
export const TERMOS_BUSCA_SUGERIR_CANCELAR_LABEL = "Cancelar";
export const TERMOS_BUSCA_SUGERIR_SUCESSO_MESSAGE =
  "Sugestão enviada. Ela passará a valer na busca depois da aprovação da gestão.";

export const TERMO_BUSCA_MIN_CHARS = 3;
export const TERMO_BUSCA_MAX_CHARS = 30;

export const TERMOS_BUSCA_ERRO_INVALIDO_MESSAGE =
  "Use de 3 a 30 caracteres: apenas letras, números, espaços e hífens.";
export const TERMOS_BUSCA_ERRO_JA_APROVADO_MESSAGE =
  "Este termo já está cadastrado para este produto.";
export const TERMOS_BUSCA_ERRO_JA_PENDENTE_MESSAGE =
  "Este termo já foi sugerido para este produto e aguarda aprovação.";
export const TERMOS_BUSCA_ERRO_DESATIVADO_MESSAGE =
  "Este termo já foi usado neste produto e foi removido pela gestão.";
export const TERMOS_BUSCA_ERRO_DESATIVADO_ADMIN_MESSAGE =
  "Este termo já existiu neste produto e está desativado. Reative-o no histórico em vez de adicionar de novo.";
export const TERMOS_BUSCA_ERRO_SEM_PERMISSAO_MESSAGE =
  "Você não tem permissão para gerenciar termos de busca.";
export const TERMOS_BUSCA_ERRO_TRANSICAO_MESSAGE =
  "Este termo já foi alterado por outra pessoa. Atualize a lista.";
export const TERMOS_BUSCA_ERRO_GENERICO_MESSAGE =
  "Não foi possível concluir agora. Tente novamente.";

// Management area (Administrativo → Termos de busca). Access is the explicit
// funcionarios.pode_gerenciar_termos_busca capability, never cargo.
export const TERMOS_BUSCA_ADMIN_TITLE = "Termos de busca";
// Kept to one line so the card matches the height of its hub siblings.
export const TERMOS_BUSCA_ADMIN_CARD_DESCRIPTION = "Gerencie os termos de busca dos produtos.";
export const TERMOS_BUSCA_ADMIN_LINK_LABEL = "Gerenciar termos de busca";
export const TERMOS_BUSCA_ADMIN_TAB_PENDENTES_LABEL = "Pendentes";
export const TERMOS_BUSCA_ADMIN_TAB_GERENCIAR_LABEL = "Gerenciar termos";

export const TERMOS_BUSCA_PENDENTES_VAZIO_MESSAGE = "Nenhuma sugestão aguardando aprovação.";
export const TERMOS_BUSCA_PENDENTES_ERRO_MESSAGE =
  "Não foi possível carregar as sugestões pendentes. Tente novamente.";
export const TERMOS_BUSCA_SUGERIDO_POR_PREFIX = "Sugerido por";
export const TERMOS_BUSCA_TERMOS_APROVADOS_LABEL = "Termos aprovados";
export const TERMOS_BUSCA_TERMO_PROPOSTO_LABEL = "Termo proposto";
export const TERMOS_BUSCA_TERMO_ORIGINAL_PREFIX = "Sugestão original:";
export function getTermosBuscaOutrosProdutosLabel(count: number): string {
  return count === 1 ? "Já aprovado em 1 outro produto" : `Já aprovado em ${count} outros produtos`;
}

export const TERMOS_BUSCA_APROVAR_LABEL = "Aprovar";
export const TERMOS_BUSCA_EDITAR_APROVAR_LABEL = "Editar e aprovar";
export const TERMOS_BUSCA_REJEITAR_LABEL = "Rejeitar";
export const TERMOS_BUSCA_CONFIRMAR_LABEL = "Confirmar";
export const TERMOS_BUSCA_CANCELAR_LABEL = "Cancelar";

export const TERMOS_BUSCA_GERENCIAR_DICA_MESSAGE =
  "Busque e selecione um produto para ver e gerenciar seus termos de busca.";
export const TERMOS_BUSCA_GERENCIAR_ERRO_MESSAGE =
  "Não foi possível carregar os termos deste produto. Tente novamente.";
export const TERMOS_BUSCA_ADICIONAR_LABEL = "Adicionar termo";
export const TERMOS_BUSCA_ADICIONAR_PLACEHOLDER = "Novo termo (ex.: gola alta)";
export const TERMOS_BUSCA_ADICIONANDO_LABEL = "Adicionando...";
export const TERMOS_BUSCA_DESATIVAR_LABEL = "Desativar";
export const TERMOS_BUSCA_REATIVAR_LABEL = "Reativar";
export const TERMOS_BUSCA_HISTORICO_VAZIO_MESSAGE = "Sem histórico para este produto.";
export function getTermosBuscaHistoricoLabel(count: number): string {
  return `Ver histórico (${count})`;
}
export const TERMOS_BUSCA_STATUS_REJEITADO_LABEL = "Rejeitado";
export const TERMOS_BUSCA_STATUS_DESATIVADO_LABEL = "Desativado";
export const TERMOS_BUSCA_STATUS_PENDENTE_LABEL = "Aguardando aprovação";
export const TERMOS_BUSCA_ORIGEM_ADMIN_LABEL = "Adicionado pela gestão";

// -----------------------------------------------------------------------------
// Limpeza V1 (Operações → Limpeza) — Varrer / Passar pano automated cleaning
// assignments, generated from Escala. Gerenciar tab is only shown to
// Gerente/Administrador (see MANAGER_CARGO/ADMINISTRATOR_CARGO).
// -----------------------------------------------------------------------------
export const LIMPEZA_TITLE = "Escala de Limpeza";
export const LIMPEZA_CARD_DESCRIPTION = "Varrer e passar pano, distribuídos pela escala do dia.";
export const LIMPEZA_PAGE_SUBTITLE = "Responsáveis por varrer e passar pano, a partir da escala.";

export const LIMPEZA_TAB_HOJE_LABEL = "Hoje";
export const LIMPEZA_TAB_MES_LABEL = "Mês";
export const LIMPEZA_TAB_GERENCIAR_LABEL = "Gerenciar";

export const LIMPEZA_TAREFA_LABELS: Record<"varrer" | "passar_pano", string> = {
  varrer: "Varrer",
  passar_pano: "Passar pano",
};

// Icons are always paired with the text label above (LIMPEZA_TAREFA_LABELS)
// — never rely on the icon alone to convey which task it is.
export const LIMPEZA_TAREFA_ICONS: Record<"varrer" | "passar_pano", string> = {
  varrer: "🧹",
  passar_pano: "🧽",
};

export const LIMPEZA_TURNO_LABELS: Record<"manha" | "tarde", string> = {
  manha: "Manhã",
  tarde: "Tarde",
};

export const LIMPEZA_DIA_ANTERIOR_LABEL = "Dia anterior";
export const LIMPEZA_PROXIMO_DIA_LABEL = "Próximo dia";
export const LIMPEZA_HOJE_LABEL = "Hoje";
export const LIMPEZA_MES_ANTERIOR_LABEL = "Mês anterior";
export const LIMPEZA_PROXIMO_MES_LABEL = "Próximo mês";

export const LIMPEZA_CARREGANDO_MESSAGE = "Carregando limpeza...";
export const LIMPEZA_ERRO_MESSAGE = "Não foi possível carregar a limpeza. Tente novamente.";
export const LIMPEZA_DIA_VAZIO_MESSAGE =
  "Nenhuma atribuição de limpeza para este dia (verifique se a escala do mês já foi publicada).";

export const LIMPEZA_SEM_CANDIDATO_LABEL = "Sem funcionário elegível";
export const LIMPEZA_CONFLITO_LABEL = "Conflito — requer atenção da gestão";
export const LIMPEZA_MANUAL_LABEL = "Atribuição manual";

export const LIMPEZA_CONCLUIR_LABEL = "Concluído";
export const LIMPEZA_CONCLUINDO_LABEL = "Concluindo...";
export function getLimpezaConcluidoLabel(horaFormatada: string): string {
  return `Concluído às ${horaFormatada}`;
}
export function getLimpezaConcluidoPorLabel(apelido: string, horaFormatada: string): string {
  return `Concluído por ${apelido} às ${horaFormatada}`;
}

export const LIMPEZA_CONCLUIR_ERRO_GENERICO_MESSAGE =
  "Não foi possível concluir agora. Tente novamente.";
export const LIMPEZA_ATRIBUICAO_NAO_ENCONTRADA_MESSAGE =
  "Esta atribuição não foi encontrada. Atualize a página.";
export const LIMPEZA_SEM_PERMISSAO_CONCLUIR_MESSAGE =
  "Você não tem permissão para concluir esta tarefa.";
export const LIMPEZA_ATRIBUICAO_SEM_FUNCIONARIO_MESSAGE =
  "Nenhum funcionário está atribuído a esta tarefa ainda.";
export const LIMPEZA_ATRIBUICAO_EM_CONFLITO_MESSAGE =
  "Esta atribuição está em conflito e precisa ser resolvida pela gestão antes de ser concluída.";

// Mês (transparency summary). Mobile layout: two columns — "Distribuição"
// (varrer/pano/total) and "Execução" (concluídos/não concluídos).
export const LIMPEZA_MES_DISTRIBUICAO_TITLE = "Distribuição";
export const LIMPEZA_MES_EXECUCAO_TITLE = "Execução";
export const LIMPEZA_MES_VARRER_COLUNA_LABEL = "Varrer atribuídos";
export const LIMPEZA_MES_PASSAR_PANO_COLUNA_LABEL = "Pano atribuídos";
export const LIMPEZA_MES_TOTAL_COLUNA_LABEL = "Total";
export const LIMPEZA_MES_CONCLUIDOS_COLUNA_LABEL = "Concluídos";
// Renamed from "Pendentes" (misleading — implied every open assignment,
// including future ones, was overdue). Counts only past, not-yet-completed
// assignments; see get_limpeza_mes's nao_concluidos column.
export const LIMPEZA_MES_NAO_CONCLUIDOS_COLUNA_LABEL = "Não concluídos";
export const LIMPEZA_MES_NAO_CONCLUIDOS_HINT = "Não concluídos considera somente dias anteriores.";
export const LIMPEZA_MES_VAZIO_MESSAGE = "Nenhum funcionário elegível para limpeza este mês.";

// Gerenciar tab: "Atribuições do mês" (every assignment, with Alterar) is
// the primary management surface; "Exceções" (conflicts, sync failures,
// missed) is a separate, secondary section below it.
export const LIMPEZA_GERENCIAL_ATRIBUICOES_TITLE = "Atribuições do mês";
export const LIMPEZA_GERENCIAL_ATRIBUICOES_VAZIO_MESSAGE =
  "Nenhuma atribuição de limpeza este mês.";
export const LIMPEZA_GERENCIAL_ATRIBUICOES_ERRO_MESSAGE =
  "Não foi possível carregar as atribuições do mês. Tente novamente.";
export const LIMPEZA_GERENCIAL_TITLE = "Exceções";
export const LIMPEZA_GERENCIAL_VAZIO_MESSAGE = "Nenhuma exceção este mês.";
export const LIMPEZA_GERENCIAL_ERRO_MESSAGE =
  "Não foi possível carregar as exceções. Tente novamente.";
export const LIMPEZA_GERENCIAL_ATRASADA_LABEL = "Atrasada";
export const LIMPEZA_GERENCIAL_ALTERAR_LABEL = "Alterar";
export const LIMPEZA_GERENCIAL_SALVANDO_LABEL = "Salvando...";
export const LIMPEZA_GERENCIAL_SALVAR_LABEL = "Salvar";
export const LIMPEZA_GERENCIAL_CANCELAR_LABEL = "Cancelar";
export const LIMPEZA_GERENCIAL_SELECIONE_FUNCIONARIO_LABEL = "Selecione um funcionário";
export function getLimpezaGerencialDataTurnoLabel(
  dataFormatada: string,
  turnoLabel: string,
): string {
  return `${dataFormatada} · ${turnoLabel}`;
}

// Fallback manual resync (limpeza_sincronizar_manual) — recovery path if the
// Escala-publish-time sync ever failed silently. Not the primary sync path.
export const LIMPEZA_SINCRONIZAR_LABEL = "Sincronizar";
export const LIMPEZA_SINCRONIZANDO_LABEL = "Sincronizando...";
export const LIMPEZA_SINCRONIZAR_SUCESSO_MESSAGE = "Limpeza sincronizada com a escala atual.";

// Sync failure visibility (Gerente/Administrador only) — surfaces a
// synchronization that was swallowed to protect Escala publication.
export function getLimpezaSyncPendenciaMessage(dataFormatada: string): string {
  return `Limpeza não sincronizada com a Escala em ${dataFormatada}.`;
}
export const LIMPEZA_SYNC_PENDENCIAS_ERRO_MESSAGE =
  "Não foi possível verificar pendências de sincronização.";

export const LIMPEZA_MANUAL_ERRO_GENERICO_MESSAGE =
  "Não foi possível salvar a alteração. Tente novamente.";
export const LIMPEZA_SEM_PERMISSAO_LIMPEZA_MESSAGE =
  "Você não tem permissão para gerenciar a limpeza.";
export const LIMPEZA_FUNCIONARIO_INDISPONIVEL_MESSAGE =
  "Este funcionário não está escalado para trabalhar neste turno.";
export const LIMPEZA_CONFLITO_MESMA_PESSOA_MESSAGE =
  "Este funcionário já está atribuído à outra tarefa deste turno.";
export const LIMPEZA_ATRIBUICAO_CONCLUIDA_MESSAGE =
  "Esta atribuição já foi concluída e não pode mais ser alterada.";

// -----------------------------------------------------------------------------
// Estoque — Organização Semanal V1 (Operações → Organização Semanal) — one
// estante (1-41) per week per eligible employee, generated from Escala.
// Gerenciar tab is only shown to Gerente/Administrador (see
// MANAGER_CARGO/ADMINISTRATOR_CARGO). No manual reassignment or
// manager-completes-on-behalf in V1 — see the RPC migrations for why.
// -----------------------------------------------------------------------------
export const ESTOQUE_ORGANIZACAO_TITLE = "Organização Semanal";
export const ESTOQUE_ORGANIZACAO_CARD_DESCRIPTION =
  "Uma estante por semana, em rodízio, a partir da escala.";
export const ESTOQUE_ORGANIZACAO_PAGE_SUBTITLE =
  "Sua estante da semana e as diretrizes de organização.";

export const ESTOQUE_ORGANIZACAO_SEMANA_HEADER_PREFIX = "Semana de";

export const ESTOQUE_ORGANIZACAO_TAB_SEMANA_LABEL = "Semana";
export const ESTOQUE_ORGANIZACAO_TAB_GERENCIAR_LABEL = "Gerenciar";

export const ESTOQUE_ORGANIZACAO_CARREGANDO_MESSAGE = "Carregando organização semanal...";
export const ESTOQUE_ORGANIZACAO_ERRO_MESSAGE =
  "Não foi possível carregar a organização semanal. Tente novamente.";
export const ESTOQUE_ORGANIZACAO_SEMANA_VAZIA_MESSAGE =
  "Nenhuma estante atribuída esta semana (verifique se a escala já foi publicada).";

export function getEstoqueOrganizacaoEstanteLabel(numeroEstante: number): string {
  return `Estante ${numeroEstante}`;
}
export function getEstoqueOrganizacaoPrateleirasLabel(prateleirasConcluidas: number): string {
  return `${prateleirasConcluidas}/5 prateleiras`;
}
export function getEstoqueOrganizacaoConcluidoLabel(horaFormatada: string): string {
  return `Concluído às ${horaFormatada}`;
}
export function getEstoqueOrganizacaoConcluidoPorLabel(
  apelido: string,
  horaFormatada: string,
): string {
  return `Concluído por ${apelido} às ${horaFormatada}`;
}
export const ESTOQUE_ORGANIZACAO_CONCLUIR_ESTANTE_LABEL = "Concluir estante";
export const ESTOQUE_ORGANIZACAO_CONCLUINDO_LABEL = "Concluindo...";

// Guidance shown alongside every assignment as informational text, never as
// checkboxes — the employee's own 0-5 progress is the only interactive
// control (product decision).
export const ESTOQUE_ORGANIZACAO_DIRETRIZES_TITLE = "Diretrizes de organização";
export const ESTOQUE_ORGANIZACAO_DIRETRIZES: readonly { titulo: string; texto: string }[] = [
  {
    titulo: "Conferência de Mix",
    texto: "Validar se os produtos em cada pilha correspondem exatamente à sinalização da placa.",
  },
  {
    titulo: "Visibilidade da Referência/Tamanho",
    texto:
      "Posicionar a etiqueta de modo que fique visível e centralizada na parte superior da dobra/sacola.",
  },
  {
    titulo: "Padronização Cromática",
    texto: "Repor as peças mantendo a organização por cores.",
  },
];

export const ESTOQUE_ORGANIZACAO_PROGRESSO_ERRO_GENERICO_MESSAGE =
  "Não foi possível salvar o progresso agora. Tente novamente.";
export const ESTOQUE_ORGANIZACAO_ATRIBUICAO_NAO_ENCONTRADA_MESSAGE =
  "Esta atribuição não foi encontrada. Atualize a página.";
export const ESTOQUE_ORGANIZACAO_SEM_PERMISSAO_PROGRESSO_MESSAGE =
  "Você só pode atualizar o progresso da sua própria estante.";
export const ESTOQUE_ORGANIZACAO_SEMANA_ENCERRADA_MESSAGE =
  "Esta semana já foi encerrada e não pode mais ser alterada.";
export const ESTOQUE_ORGANIZACAO_PROGRESSO_INVALIDO_MESSAGE =
  "Progresso inválido. Escolha um valor entre 0 e 5.";

// Gerenciar tab: week selector + read-only team table. No manual
// reassignment and no monthly/quarterly analytics in V1 (Blueprint scope).
export const ESTOQUE_ORGANIZACAO_SEMANA_ANTERIOR_LABEL = "Semana anterior";
export const ESTOQUE_ORGANIZACAO_PROXIMA_SEMANA_LABEL = "Próxima semana";
export const ESTOQUE_ORGANIZACAO_SEMANA_ATUAL_LABEL = "Semana atual";

export const ESTOQUE_ORGANIZACAO_GERENCIAL_TITLE = "Estantes da semana";
export const ESTOQUE_ORGANIZACAO_GERENCIAL_VAZIO_MESSAGE =
  "Nenhuma estante atribuída nesta semana.";
export const ESTOQUE_ORGANIZACAO_GERENCIAL_ERRO_MESSAGE =
  "Não foi possível carregar as estantes desta semana. Tente novamente.";

export const ESTOQUE_ORGANIZACAO_GERENCIAL_ATRIBUIDAS_LABEL = "Atribuídas";
export const ESTOQUE_ORGANIZACAO_GERENCIAL_CONCLUIDAS_LABEL = "Concluídas";
// "Pendentes" for the current (still-open) week; "Não concluídas" once the
// week has closed — same underlying count (prateleiras_concluidas < 5),
// different framing depending on whether the week can still change.
export const ESTOQUE_ORGANIZACAO_GERENCIAL_PENDENTES_LABEL = "Pendentes";
export const ESTOQUE_ORGANIZACAO_GERENCIAL_NAO_CONCLUIDAS_LABEL = "Não concluídas";

export const ESTOQUE_ORGANIZACAO_SEM_PERMISSAO_GERENCIAL_MESSAGE =
  "Você não tem permissão para gerenciar a organização semanal.";

// Fallback manual resync (estoque_organizacao_sincronizar_manual) — recovery
// path if the Escala-publish-time sync ever failed silently, mirroring
// Limpeza's own "Sincronizar" action.
export const ESTOQUE_ORGANIZACAO_SINCRONIZAR_LABEL = "Sincronizar";
export const ESTOQUE_ORGANIZACAO_SINCRONIZANDO_LABEL = "Sincronizando...";
export const ESTOQUE_ORGANIZACAO_MANUAL_ERRO_GENERICO_MESSAGE =
  "Não foi possível sincronizar agora. Tente novamente.";

export function getEstoqueOrganizacaoSyncPendenciaMessage(semanaFormatada: string): string {
  return `Organização semanal não sincronizada com a Escala na semana de ${semanaFormatada}.`;
}

// Trello #12: Vendas hub + Relatório de vendas (Slice B, mock data only).
export const LISTA_DA_VEZ_CARD_DESCRIPTION = "Veja a ordem de atendimento da equipe.";
export const CONSULTA_ESTOQUE_CARD_DESCRIPTION = "Consulte produtos, cores e tamanhos disponíveis.";
export const RELATORIO_VENDAS_TITLE = "Relatório de vendas";
export const RELATORIO_VENDAS_CARD_DESCRIPTION = "Acompanhe as vendas e indicadores da equipe.";
export const RELATORIO_VENDAS_ERRO_MESSAGE =
  "Não foi possível carregar o relatório. Tente novamente.";
export const RELATORIO_VENDAS_VAZIO_MESSAGE = "Ainda não há vendas registradas neste período.";
export const RELATORIO_VENDAS_TENTAR_NOVAMENTE_LABEL = "Tentar novamente";
// Period selector (order = display order). `value` is the exact key accepted
// by get_vendas_metricas_periodo; the server resolves the date range.
export const RELATORIO_VENDAS_PERIODOS = [
  { value: "hoje", label: "Hoje" },
  { value: "mes", label: "Mês" },
  { value: "ano", label: "Ano" },
  { value: "ultimos_12_meses", label: "12M" },
] as const;
export const RELATORIO_VENDAS_PERIODO_PADRAO = "hoje";
export const RELATORIO_VENDAS_PERIODO_ARIA_LABEL = "Período do relatório";
// Views inside Relatório de vendas: salesperson table vs. store-level comparison.
export const RELATORIO_VENDAS_VISOES = [
  { value: "equipe", label: "Equipe" },
  { value: "comparativo", label: "Comparativo" },
] as const;
export const RELATORIO_VENDAS_VISAO_PADRAO = "equipe";
export const RELATORIO_VENDAS_VISAO_ARIA_LABEL = "Visão do relatório";
export const RELATORIO_VENDAS_INCLUIR_HOJE_LABEL = "Incluir hoje";
export const RELATORIO_VENDAS_COMPARATIVO_COLUNAS = [
  "R$",
  "Peças Líq.",
  "Tickets",
  "PA",
  "Ticket Méd.",
  "PM",
] as const;
export const RELATORIO_VENDAS_COMPARATIVO_VARIACAO_LABEL = "%Δ";
// First-column header per period (rows are days / months / years / windows).
export const RELATORIO_VENDAS_COMPARATIVO_ROTULO_COLUNA = "Período";
export const RELATORIO_VENDAS_COMPARATIVO_ARIA_LABEL = "Comparativo de vendas da loja por ano";
export const RELATORIO_VENDAS_OUTROS_LABEL = "Outros";
export const RELATORIO_VENDAS_TOTAL_LABEL = "Total";
export const RELATORIO_VENDAS_COLUMNS = [
  "Vendedor",
  "R$",
  "Peças",
  "Trocas",
  "Peças Líq.",
  "Tickets",
  "PA",
  "Ticket Méd.",
  "PM",
] as const;

// Product image review (Trello #10, Slice 5A). Access is the explicit
// funcionarios.pode_gerenciar_imagens_produto capability, never cargo.
// "Aprovada" means formally approved by a reviewer — NOT yet visible to the
// store; publication is a separate, later step done by the worker.
export const IMAGENS_PRODUTO_TITLE = "Imagens de produto";
export const IMAGENS_PRODUTO_CARD_DESCRIPTION = "Revise e aprove as imagens dos produtos.";
export const IMAGENS_PRODUTO_PAGE_SUBTITLE =
  "Escolha a imagem principal e, se quiser, uma secundária. Só aparecem como selecionáveis imagens de produto sem pessoas.";
export const IMAGENS_PRODUTO_FILA_TITLE = "Aguardando revisão";
export const IMAGENS_PRODUTO_FILA_VAZIO_MESSAGE = "Nenhum produto aguardando revisão.";
export const IMAGENS_PRODUTO_ERRO_CARREGAR_MESSAGE =
  "Não foi possível carregar os produtos para revisão. Tente novamente.";
export const IMAGENS_PRODUTO_TENTAR_NOVAMENTE_LABEL = "Tentar novamente";
export const IMAGENS_PRODUTO_STATUS_PENDENTE_LABEL = "Pendente";
export const IMAGENS_PRODUTO_COR_PREFIX = "Cor";
export const IMAGENS_PRODUTO_ADQUIRIDO_PREFIX = "Adquirido em";
export const IMAGENS_PRODUTO_SEM_NOME_LABEL = "Produto sem nome cadastrado";
export const IMAGENS_PRODUTO_VOLTAR_FILA_LABEL = "Voltar à lista";
export const IMAGENS_PRODUTO_REVISAR_LABEL = "Revisar";
export const IMAGENS_PRODUTO_SEM_IMAGENS_MESSAGE = "Este produto não tem imagens na galeria.";
export const IMAGENS_PRODUTO_SEM_ELEGIVEIS_MESSAGE =
  "Nenhuma imagem desta galeria é elegível. Rejeite o produto para registrar o motivo.";
export const IMAGENS_PRODUTO_GALERIA_LABEL = "Galeria";
export const IMAGENS_PRODUTO_PRINCIPAL_LABEL = "Principal";
export const IMAGENS_PRODUTO_SECUNDARIA_LABEL = "Secundária";
export const IMAGENS_PRODUTO_RECOMENDADA_IA_LABEL = "Recomendada pela IA";
export const IMAGENS_PRODUTO_INELEGIVEL_LABEL = "Não elegível";
export const IMAGENS_PRODUTO_ESCOLHER_PRINCIPAL_LABEL = "Usar como principal";
export const IMAGENS_PRODUTO_ESCOLHER_SECUNDARIA_LABEL = "Usar como secundária";
export const IMAGENS_PRODUTO_LIMPAR_SECUNDARIA_LABEL = "Remover secundária";
export const IMAGENS_PRODUTO_USAR_RECOMENDACAO_LABEL = "Usar recomendação da IA";
export const IMAGENS_PRODUTO_SELECAO_TITLE = "Seleção final";
export const IMAGENS_PRODUTO_SELECAO_VAZIA_MESSAGE = "Escolha uma imagem principal.";
export const IMAGENS_PRODUTO_SEM_SECUNDARIA_LABEL = "Sem imagem secundária";
export const IMAGENS_PRODUTO_CONFIANCA_PREFIX = "Confiança da IA:";
export const IMAGENS_PRODUTO_LIMITACOES_TITLE = "Limitações apontadas pela IA";
export const IMAGENS_PRODUTO_LIMITACOES_HINT = "Texto gerado pela IA, exibido no idioma original.";
export const IMAGENS_PRODUTO_CONFIANCA_LABELS: Readonly<Record<string, string>> = {
  high: "alta",
  medium: "média",
  low: "baixa",
};
export const IMAGENS_PRODUTO_APROVAR_LABEL = "Aprovar seleção";
export const IMAGENS_PRODUTO_REJEITAR_LABEL = "Rejeitar imagens";
export const IMAGENS_PRODUTO_CANCELAR_LABEL = "Cancelar";
export const IMAGENS_PRODUTO_ENVIANDO_LABEL = "Enviando...";
export const IMAGENS_PRODUTO_OBSERVACAO_LABEL = "Observação interna (opcional)";
export const IMAGENS_PRODUTO_OBSERVACAO_HELP =
  "Registrada junto com a decisão, para consulta administrativa. Não é exibida para os vendedores.";
export const IMAGENS_PRODUTO_REJEITAR_MOTIVO_LABEL = "Motivo da rejeição (obrigatório)";
export const IMAGENS_PRODUTO_REJEITAR_CONFIRMAR_TITLE = "Rejeitar estas imagens?";
export const IMAGENS_PRODUTO_REJEITAR_CONFIRMAR_LABEL = "Confirmar rejeição";
export const IMAGENS_PRODUTO_APROVADO_MESSAGE = "Imagens aprovadas! Publicação pendente.";
export const IMAGENS_PRODUTO_REJEITADO_MESSAGE = "Imagens rejeitadas.";
export const IMAGENS_PRODUTO_PESSOA_LABEL = "Pessoa na imagem";
export const IMAGENS_PRODUTO_SEM_AVALIACAO_LABEL = "Sem avaliação da IA";
export const IMAGENS_PRODUTO_AVALIACAO_AMBIGUA_LABEL = "Avaliação da IA inconsistente";
export const IMAGENS_PRODUTO_NAO_E_FOTO_LABEL = "Não é foto de produto";
export const IMAGENS_PRODUTO_ORIGEM_NAO_PERMITIDA_LABEL = "Origem da imagem não permitida";
export const IMAGENS_PRODUTO_SEM_PESSOA_LABEL = "Produto sem pessoa";
export const IMAGENS_PRODUTO_ERRO_SEM_PERMISSAO_MESSAGE =
  "Você não tem permissão para revisar imagens de produto.";
export const IMAGENS_PRODUTO_ERRO_TRANSICAO_MESSAGE =
  "Este produto já foi revisado por outra pessoa. Atualize a lista.";
export const IMAGENS_PRODUTO_ERRO_INELEGIVEL_MESSAGE =
  "Uma das imagens escolhidas não é elegível (pessoa na imagem ou avaliação ausente). Escolha outra.";
export const IMAGENS_PRODUTO_ERRO_IDENTIDADE_MESSAGE =
  "A identidade deste produto/cor não foi verificada. Não é possível aprovar.";
export const IMAGENS_PRODUTO_ERRO_MOTIVO_MESSAGE = "Informe o motivo da rejeição.";
export const IMAGENS_PRODUTO_ERRO_GENERICO_MESSAGE =
  "Não foi possível concluir agora. Tente novamente.";

// Trello #64 — review states, approvals audit and administrator corrections.
export const IMAGENS_PRODUTO_ABA_REVISAO_LABEL = "Revisão";
export const IMAGENS_PRODUTO_ABA_AUDITORIA_LABEL = "Aprovações";
export const IMAGENS_PRODUTO_ABA_REAQUISICOES_LABEL = "Rejeições e novas aquisições";
export const IMAGENS_PRODUTO_ESTADO_FILTRO_LABEL = "Situação dos produtos";
export const IMAGENS_PRODUTO_ESTADO_LABELS = {
  pronta: "Prontos para revisão",
  aguardando_avaliacao: "Aguardando avaliação da IA",
  avaliacao_esgotada: "Avaliação da IA não concluída",
  sem_imagem_elegivel: "Sem imagem elegível",
} as const;
export const IMAGENS_PRODUTO_ESTADO_BADGES = {
  pronta: "Pronto para revisão",
  aguardando_avaliacao: "Aguardando IA",
  avaliacao_esgotada: "IA não concluiu",
  sem_imagem_elegivel: "Sem imagem elegível",
} as const;
export const IMAGENS_PRODUTO_ESTADO_AVISOS = {
  pronta: null,
  aguardando_avaliacao:
    "A IA ainda não avaliou estas imagens. Isso não é uma rejeição: o produto entra na revisão assim que a avaliação terminar.",
  avaliacao_esgotada:
    "A IA tentou avaliar estas imagens 3 vezes sem sucesso. Isso não é uma rejeição: um administrador pode aprovar com exceção ou pedir nova aquisição.",
  sem_imagem_elegivel:
    "A IA avaliou as imagens e nenhuma pode ser aprovada normalmente (pessoa na imagem ou avaliação inconclusiva).",
} as const;
export const IMAGENS_PRODUTO_FILA_ESTADO_VAZIO_MESSAGE = "Nenhum produto nesta situação.";
export const IMAGENS_PRODUTO_ORIGEM_CORRECAO_LABEL = "Correção";
export const IMAGENS_PRODUTO_ORIGEM_REAQUISICAO_LABEL = "Nova aquisição";
export const IMAGENS_PRODUTO_ORIGEM_MOTIVO_PREFIX = "Motivo do administrador:";
export const IMAGENS_PRODUTO_EXIGE_HUMANO_LABEL = "Exige aprovação humana";
export const IMAGENS_PRODUTO_TENTATIVAS_LABEL = "Tentativas da IA";

export const IMAGENS_PRODUTO_EXCECAO_ATIVAR_LABEL = "Aprovar com exceção";
export const IMAGENS_PRODUTO_EXCECAO_SAIR_LABEL = "Voltar à aprovação normal";
export const IMAGENS_PRODUTO_EXCECAO_MODO_MESSAGE =
  "Modo exceção: você pode escolher imagens sem avaliação positiva da IA. Imagens com pessoa, que não são foto de produto ou de origem não permitida continuam bloqueadas.";
export const IMAGENS_PRODUTO_EXCECAO_SELECIONAVEL_LABEL = "Selecionável com exceção";
export const IMAGENS_PRODUTO_EXCECAO_CONFIRMAR_TITLE = "Aprovar com exceção?";
export const IMAGENS_PRODUTO_EXCECAO_DESCRICAO =
  "A seleção será publicada sem avaliação positiva da IA em pelo menos uma imagem. Seu nome, a data e o motivo ficam registrados.";
export const IMAGENS_PRODUTO_EXCECAO_MOTIVO_LABEL = "Motivo da exceção (obrigatório)";
export const IMAGENS_PRODUTO_EXCECAO_CHECKBOX_LABEL =
  "Conferi as imagens selecionadas: mostram somente o produto, sem pessoas.";
export const IMAGENS_PRODUTO_EXCECAO_CONFIRMAR_LABEL = "Confirmar aprovação";
export const IMAGENS_PRODUTO_EXCECAO_APROVADO_MESSAGE =
  "Aprovado com exceção! Publicação pendente.";
export const IMAGENS_PRODUTO_EXCECAO_SELECAO_MESSAGE =
  "Escolha ao menos uma imagem sem avaliação positiva da IA. Se todas foram aprovadas pela IA, use a aprovação normal.";

export const IMAGENS_PRODUTO_REAQUISICAO_LABEL = "Solicitar nova aquisição";
export const IMAGENS_PRODUTO_REAQUISICAO_TITLE = "Solicitar nova aquisição das imagens?";
export const IMAGENS_PRODUTO_REAQUISICAO_DESCRICAO_PENDENTE =
  "Este produto sairá da revisão (registrado como rejeitado, com o motivo) e as imagens serão buscadas novamente no site da Lacoste na próxima execução. O novo resultado exigirá aprovação humana.";
export const IMAGENS_PRODUTO_REAQUISICAO_DESCRICAO_APROVADO =
  "As imagens serão buscadas novamente no site da Lacoste na próxima execução. A aprovação e a publicação atuais não mudam; revogue a publicação se ela não puder continuar visível. O novo resultado exigirá aprovação humana.";
export const IMAGENS_PRODUTO_REAQUISICAO_MOTIVO_LABEL = "Motivo (obrigatório)";
export const IMAGENS_PRODUTO_REAQUISICAO_CONFIRMAR_LABEL = "Solicitar";
export const IMAGENS_PRODUTO_REAQUISICAO_OK_MESSAGE =
  "Nova aquisição solicitada. O novo resultado aparecerá na revisão.";

export const IMAGENS_PRODUTO_REAQUISICOES_PENDENTES_TITLE = "Novas aquisições solicitadas";
export const IMAGENS_PRODUTO_REAQUISICOES_PENDENTES_AJUDA =
  "Aguardando a próxima execução. Cancele se o pedido não for mais necessário.";
export const IMAGENS_PRODUTO_REAQUISICOES_PENDENTES_VAZIO_MESSAGE =
  "Nenhuma nova aquisição aguardando.";
export const IMAGENS_PRODUTO_REJEITADAS_TITLE = "Rejeitadas";
export const IMAGENS_PRODUTO_REJEITADAS_AJUDA =
  "Produtos cuja última decisão foi a rejeição. Você pode reavaliar as imagens já adquiridas ou pedir uma nova aquisição.";
export const IMAGENS_PRODUTO_REJEITADAS_VAZIO_MESSAGE = "Nenhuma rejeição para rever.";
export const IMAGENS_PRODUTO_REAQUISICOES_ERRO_MESSAGE =
  "Não foi possível carregar as novas aquisições. Tente novamente.";
export const IMAGENS_PRODUTO_REJEITADO_POR_PREFIX = "Rejeitado por";
export const IMAGENS_PRODUTO_SOLICITADO_POR_PREFIX = "Solicitado por";
export const IMAGENS_PRODUTO_MOTIVO_PREFIX = "Motivo:";
export const IMAGENS_PRODUTO_REAQUISICAO_REJEITADA_DESCRICAO =
  "As imagens serão buscadas novamente no site da Lacoste na próxima execução. A rejeição continua no histórico. O novo resultado exigirá aprovação humana.";
export const IMAGENS_PRODUTO_REAVALIAR_LABEL = "Reavaliar imagens";
export const IMAGENS_PRODUTO_REAVALIAR_TITLE = "Reavaliar as imagens já adquiridas?";
export const IMAGENS_PRODUTO_REAVALIAR_DESCRICAO =
  "As mesmas imagens já adquiridas voltam para a revisão, sem buscar de novo no site da Lacoste. A rejeição continua no histórico. O novo item exigirá aprovação humana.";
export const IMAGENS_PRODUTO_REAVALIAR_MOTIVO_LABEL = "Por que reavaliar (obrigatório)";
export const IMAGENS_PRODUTO_REAVALIAR_CONFIRMAR_LABEL = "Enviar para revisão";
export const IMAGENS_PRODUTO_CANCELAR_REAQUISICAO_LABEL = "Cancelar solicitação";
export const IMAGENS_PRODUTO_CANCELAR_REAQUISICAO_TITLE = "Cancelar esta nova aquisição?";
export const IMAGENS_PRODUTO_CANCELAR_REAQUISICAO_DESCRICAO =
  "O pedido deixa de ser atendido pela próxima execução. O pedido e o cancelamento ficam no histórico, com seu nome e o motivo.";
export const IMAGENS_PRODUTO_CANCELAR_REAQUISICAO_MOTIVO_LABEL =
  "Motivo do cancelamento (obrigatório)";
export const IMAGENS_PRODUTO_CANCELAR_REAQUISICAO_CONFIRMAR_LABEL = "Cancelar solicitação";
export const IMAGENS_PRODUTO_CANCELAR_REAQUISICAO_OK_MESSAGE = "Solicitação cancelada.";
export const IMAGENS_PRODUTO_ERRO_REAQUISICAO_NAO_PENDENTE_MESSAGE =
  "Esta solicitação já foi atendida ou cancelada. Atualize a lista.";
export const IMAGENS_PRODUTO_ERRO_REAQUISICAO_NAO_ENCONTRADA_MESSAGE =
  "Solicitação não encontrada. Atualize a lista.";

export const IMAGENS_PRODUTO_CORRIGIR_LABEL = "Corrigir seleção";
export const IMAGENS_PRODUTO_CORRIGIR_TITLE = "Corrigir a seleção destas imagens?";
export const IMAGENS_PRODUTO_CORRIGIR_DESCRICAO =
  "Um novo item com as mesmas imagens já adquiridas volta para a revisão, sem nova avaliação paga da IA. A decisão e a publicação atuais ficam no histórico; a publicação só é substituída quando a nova seleção for aprovada e publicada.";
export const IMAGENS_PRODUTO_CORRIGIR_MOTIVO_LABEL = "O que está errado (obrigatório)";
export const IMAGENS_PRODUTO_CORRIGIR_CONFIRMAR_LABEL = "Enviar para revisão";
export const IMAGENS_PRODUTO_CORRIGIR_OK_MESSAGE =
  "Seleção reaberta. O produto está em Revisão › Prontos para revisão.";

export const IMAGENS_PRODUTO_REVOGAR_LABEL = "Revogar publicação";
export const IMAGENS_PRODUTO_REVOGAR_TITLE = "Revogar esta publicação?";
export const IMAGENS_PRODUTO_REVOGAR_DESCRICAO =
  "As imagens deixam de aparecer na Consulta de Estoque imediatamente. A aprovação continua no histórico. Esta ação não pode ser desfeita.";
export const IMAGENS_PRODUTO_REVOGAR_MOTIVO_LABEL = "Motivo da revogação (obrigatório)";
export const IMAGENS_PRODUTO_REVOGAR_CONFIRMAR_LABEL = "Revogar";
export const IMAGENS_PRODUTO_REVOGAR_OK_MESSAGE = "Publicação revogada.";

export const IMAGENS_PRODUTO_AUDITORIA_TITLE = "Aprovações registradas";
export const IMAGENS_PRODUTO_AUDITORIA_VAZIO_MESSAGE = "Nenhuma aprovação com estes filtros.";
export const IMAGENS_PRODUTO_AUDITORIA_ERRO_MESSAGE =
  "Não foi possível carregar as aprovações. Tente novamente.";
export const IMAGENS_PRODUTO_FILTRO_ORIGEM_LABEL = "Origem";
export const IMAGENS_PRODUTO_FILTRO_DE_LABEL = "De";
export const IMAGENS_PRODUTO_FILTRO_ATE_LABEL = "Até";
export const IMAGENS_PRODUTO_FILTRO_CATEGORIA_LABEL = "Categoria";
export const IMAGENS_PRODUTO_FILTRO_VERSAO_LABEL = "Versão da política";
export const IMAGENS_PRODUTO_FILTRO_TODAS_LABEL = "Todas";
export const IMAGENS_PRODUTO_FILTRO_LIMPAR_LABEL = "Limpar filtros";
export const IMAGENS_PRODUTO_ORIGEM_APROVACAO_LABELS = {
  automatica: "Automática",
  humana: "Humana",
  excecao: "Exceção do administrador",
} as const;
export const IMAGENS_PRODUTO_CATEGORIA_LABELS: Readonly<Record<string, string>> = {
  polo: "Polo",
  tshirt: "Camiseta",
  shirt: "Camisa",
  pants: "Calça/bermuda",
  sneaker: "Tênis",
  cap: "Boné",
  accessory: "Acessório",
  other: "Outros",
};
export const IMAGENS_PRODUTO_PUBLICACAO_STATUS_LABELS = {
  pendente: "Publicação pendente",
  ativa: "Publicada",
  substituida: "Substituída",
  revogada: "Revogada",
  cancelada: "Cancelada",
} as const;
export const IMAGENS_PRODUTO_SEM_PUBLICACAO_LABEL = "Sem publicação";
export const IMAGENS_PRODUTO_APROVADO_EM_PREFIX = "Aprovado em";
export const IMAGENS_PRODUTO_APROVADO_POR_PREFIX = "por";
export const IMAGENS_PRODUTO_VERSAO_PREFIX = "Política";
export const IMAGENS_PRODUTO_DETALHES_LABEL = "Detalhes";
export const IMAGENS_PRODUTO_HISTORICO_TITLE = "Histórico desta cor";
export const IMAGENS_PRODUTO_HISTORICO_VAZIO_MESSAGE = "Sem registros.";
export const IMAGENS_PRODUTO_HISTORICO_ERRO_MESSAGE = "Não foi possível carregar o histórico.";
export const IMAGENS_PRODUTO_HISTORICO_TIPOS: Readonly<Record<string, string>> = {
  candidato_aquisicao: "Imagens adquiridas",
  candidato_reaquisicao: "Imagens adquiridas novamente",
  candidato_correcao: "Seleção reaberta para revisão",
  aprovacao_humana: "Aprovado",
  aprovacao_automatica: "Aprovado automaticamente",
  aprovacao_excecao: "Aprovado com exceção",
  rejeicao: "Rejeitado",
  publicacao_ativada: "Publicado",
  publicacao_substituida: "Publicação substituída",
  publicacao_revogada: "Publicação revogada",
  publicacao_cancelada: "Publicação cancelada",
  revogacao: "Publicação revogada",
  correcao_selecao: "Correção solicitada",
  reaquisicao: "Nova aquisição solicitada",
  cancelamento_reaquisicao: "Nova aquisição cancelada",
};
export const IMAGENS_PRODUTO_CORRECAO_EM_ANDAMENTO_MESSAGE =
  "Já existe uma revisão ou nova aquisição em andamento para esta cor.";
export const IMAGENS_PRODUTO_NAO_MAIS_RECENTE_MESSAGE =
  "Existe uma decisão mais recente para esta cor; corrija a partir dela.";
export const IMAGENS_PRODUTO_MOTIVO_HELP = "Fica registrado com seu nome e a data.";

export const IMAGENS_PRODUTO_ERRO_SEM_PERMISSAO_CORRECAO_MESSAGE =
  "Somente administradores de imagens podem fazer correções.";
export const IMAGENS_PRODUTO_ERRO_MOTIVO_OBRIGATORIO_MESSAGE = "Informe o motivo.";
export const IMAGENS_PRODUTO_ERRO_MOTIVO_LONGO_MESSAGE =
  "O motivo pode ter no máximo 500 caracteres.";
export const IMAGENS_PRODUTO_ERRO_PESSOA_MESSAGE =
  "A IA identificou uma pessoa em uma das imagens escolhidas. Essa imagem não pode ser aprovada.";
export const IMAGENS_PRODUTO_ERRO_CONFIRMACAO_MESSAGE =
  "Confirme que as imagens mostram somente o produto.";
export const IMAGENS_PRODUTO_ERRO_EXCECAO_DESNECESSARIA_MESSAGE =
  "As imagens escolhidas já foram aprovadas pela IA. Use a aprovação normal.";
export const IMAGENS_PRODUTO_ERRO_PONTUACAO_EM_ANDAMENTO_MESSAGE =
  "A IA está avaliando este produto agora. Tente novamente em alguns minutos.";
export const IMAGENS_PRODUTO_ERRO_MAIS_RECENTE_MESSAGE =
  "Existe um registro mais recente para esta cor. Atualize a lista.";
export const IMAGENS_PRODUTO_ERRO_REAQUISICAO_PENDENTE_MESSAGE =
  "Já existe uma nova aquisição solicitada para esta cor.";
export const IMAGENS_PRODUTO_ERRO_SEM_IMAGENS_MESSAGE =
  "Não há imagens adquiridas para corrigir. Solicite uma nova aquisição.";
export const IMAGENS_PRODUTO_ERRO_PUBLICACAO_MESSAGE =
  "Esta publicação não está mais ativa. Atualize a lista.";

// Consulta de Estoque — published product images.
export const PRODUTO_IMAGENS_BUCKET = "produto-imagens-publicadas";
export const ESTOQUE_IMAGEM_ABRIR_LABEL = "Ver imagens da cor";
export const ESTOQUE_IMAGEM_VIEWER_TITLE = "Imagens do produto";
export const ESTOQUE_IMAGEM_PRINCIPAL_LABEL = "Principal";
export const ESTOQUE_IMAGEM_SECUNDARIA_LABEL = "Secundária";
export const ESTOQUE_IMAGEM_ERRO_MESSAGE = "Não foi possível carregar a imagem.";
export const ESTOQUE_IMAGEM_TENTAR_NOVAMENTE_LABEL = "Tentar novamente";
export const ESTOQUE_IMAGEM_ANTERIOR_LABEL = "Imagem anterior";
export const ESTOQUE_IMAGEM_PROXIMA_LABEL = "Próxima imagem";
export const ESTOQUE_IMAGEM_COPIAR_LABEL = "Copiar imagem";
export const ESTOQUE_IMAGEM_COPIADA_MESSAGE = "Imagem copiada.";
export const ESTOQUE_IMAGEM_COPIA_FALHOU_MESSAGE = "Não foi possível copiar a imagem.";
export const ESTOQUE_IMAGEM_COMPARTILHAR_LABEL = "Compartilhar imagem";
export const ESTOQUE_IMAGEM_COMPARTILHADA_MESSAGE = "Imagem compartilhada.";
export const ESTOQUE_IMAGEM_COMPARTILHAR_FALHOU_MESSAGE = "Não foi possível compartilhar a imagem.";
