import { UserMinus, UserPlus } from "lucide-react";

import { Button } from "@/components/ui/button";
import { getIniciarParaAriaLabel, getRemoverAriaLabel } from "@/config/constants";
import { getAtendimentoCapabilities } from "@/lib/atendimento-permissions";

interface ListaVezRowActionsProps {
  nome: string;
  cargo: string;
  onRemover: () => void;
  onIniciarPara: () => void;
}

/**
 * Per-row actions for another employee in the Lista da Vez. Renders nothing
 * for Observador (read-only), the remove action only for Gerente/Administrador,
 * and the delegate-start action for every other cargo.
 */
export function ListaVezRowActions({
  nome,
  cargo,
  onRemover,
  onIniciarPara,
}: ListaVezRowActionsProps) {
  const { podeOperar, podeGerenciar } = getAtendimentoCapabilities(cargo);
  if (!podeOperar) return null;

  return (
    <div className="ml-auto flex items-center gap-1">
      {podeGerenciar && (
        // Manager/admin exception action (Milestone 2A.2, section 15) —
        // UserMinus is deliberately a different silhouette from Iniciar
        // atendimento's UserPlus below (they looked too similar at mobile icon
        // sizes with a shared UserX/UserPlus pairing), and destructive-red by
        // default (not just on hover) so this reads as the cautionary action
        // at a glance. Never shown on the employee's own row (that's what Sair
        // da Lista da Vez is for) or on Em atendimento/Finalizando rows (those
        // render via EmAtendimentoRow instead).
        <Button
          type="button"
          variant="ghost"
          size="icon"
          className="min-touch h-8 w-8 shrink-0 text-destructive hover:bg-destructive/10 hover:text-destructive"
          onClick={onRemover}
          aria-label={getRemoverAriaLabel(nome)}
        >
          <UserMinus className="h-4 w-4" aria-hidden />
        </Button>
      )}
      <Button
        type="button"
        variant="ghost"
        size="icon"
        className="min-touch h-8 w-8 shrink-0 text-muted-foreground hover:text-foreground"
        onClick={onIniciarPara}
        aria-label={getIniciarParaAriaLabel(nome)}
      >
        <UserPlus className="h-4 w-4" aria-hidden />
      </Button>
    </div>
  );
}
