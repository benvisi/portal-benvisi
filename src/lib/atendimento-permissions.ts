import { ADMINISTRATOR_CARGO, MANAGER_CARGO, OBSERVER_CARGO } from "@/config/constants";

export interface AtendimentoCapabilities {
  /**
   * Whether this cargo may see Atendimento / Lista da Vez action controls
   * (start, delegate-start, join/leave). False only for Observador, which is
   * read-only everywhere.
   */
  podeOperar: boolean;
  /** Gerente/Administrador exception actions (remove from queue, conclusão gerencial). */
  podeGerenciar: boolean;
}

/**
 * UI visibility only — never an authorization decision. The database
 * enforces the same rules against the cargo of the authenticated session
 * (assert_not_observador, and the Administrador/Gerente checks in the
 * *_gerencial and remover_* RPCs); this just avoids showing controls that
 * the server would reject.
 */
export function getAtendimentoCapabilities(
  cargo: string | null | undefined,
): AtendimentoCapabilities {
  return {
    podeOperar: cargo !== OBSERVER_CARGO,
    podeGerenciar: cargo === ADMINISTRATOR_CARGO || cargo === MANAGER_CARGO,
  };
}
