import { OBSERVADOR_READONLY_MESSAGE } from "@/config/constants";

const OBSERVADOR_READONLY_CODE = "OBSERVADOR_SOMENTE_LEITURA";
const OBSERVADOR_READONLY_SQLSTATE = "P0001";

/**
 * Distinguishes the server's Observador mutation rejection (raised via
 * `perform public.assert_not_observador(v_ctx.cargo)` — see
 * 20261127_001_add_observador_role.sql — as `raise exception using errcode =
 * 'P0001', message = 'OBSERVADOR_SOMENTE_LEITURA'`) from every other RPC
 * error, using the same message+code convention as isInvalidSessionError.
 */
export function isObservadorReadOnlyError(error: unknown): boolean {
  if (!error || typeof error !== "object") return false;
  const candidate = error as { message?: unknown; code?: unknown };
  return (
    candidate.message === OBSERVADOR_READONLY_CODE &&
    candidate.code === OBSERVADOR_READONLY_SQLSTATE
  );
}

/**
 * Returns the friendly "Acesso somente para visualização." message when
 * `error` is the Observador rejection above, or null otherwise — callers
 * fall back to whatever generic/specific error message they already show.
 */
export function getObservadorReadOnlyMessage(error: unknown): string | null {
  return isObservadorReadOnlyError(error) ? OBSERVADOR_READONLY_MESSAGE : null;
}
