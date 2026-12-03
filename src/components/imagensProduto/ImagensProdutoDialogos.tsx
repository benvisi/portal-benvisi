import { useId, useState } from "react";
import { Loader2 } from "lucide-react";

import {
  AlertDialog,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle,
} from "@/components/ui/alert-dialog";
import { Button } from "@/components/ui/button";
import { Checkbox } from "@/components/ui/checkbox";
import { Textarea } from "@/components/ui/textarea";
import {
  IMAGENS_PRODUTO_CANCELAR_LABEL,
  IMAGENS_PRODUTO_MOTIVO_HELP,
  IMAGENS_PRODUTO_REJEITAR_CONFIRMAR_LABEL,
  IMAGENS_PRODUTO_REJEITAR_CONFIRMAR_TITLE,
  IMAGENS_PRODUTO_REJEITAR_MOTIVO_LABEL,
} from "@/config/constants";

interface DialogoBase {
  open: boolean;
  busy: boolean;
  onOpenChange: (open: boolean) => void;
}

interface ConfirmarComMotivoProps extends DialogoBase {
  titulo: string;
  descricao?: string;
  motivoLabel: string;
  confirmarLabel: string;
  /** When set, a checkbox with this label must be ticked before confirming. */
  confirmacaoLabel?: string;
  destrutivo?: boolean;
  /** Error from the last attempt, shown inside the dialog. */
  erro?: string | null;
  onConfirmar: (motivo: string, confirmado: boolean) => void;
}

/**
 * Explicit confirmation with a mandatory reason (max. 500 characters, the
 * database limit). Used by every decision or correction that is recorded
 * with the employee's name.
 */
export function ConfirmarComMotivoDialog({
  open,
  busy,
  onOpenChange,
  titulo,
  descricao,
  motivoLabel,
  confirmarLabel,
  confirmacaoLabel,
  destrutivo = false,
  erro = null,
  onConfirmar,
}: ConfirmarComMotivoProps) {
  const id = useId();
  const [motivo, setMotivo] = useState("");
  const [confirmado, setConfirmado] = useState(false);
  const podeConfirmar =
    !busy && motivo.trim().length > 0 && (confirmacaoLabel === undefined || confirmado);

  return (
    <AlertDialog open={open} onOpenChange={(next) => !busy && onOpenChange(next)}>
      <AlertDialogContent>
        <AlertDialogHeader>
          <AlertDialogTitle>{titulo}</AlertDialogTitle>
          <AlertDialogDescription asChild>
            <div className="flex flex-col gap-3">
              {descricao && <p className="text-sm text-muted-foreground">{descricao}</p>}
              <div>
                <label htmlFor={`${id}-motivo`} className="text-sm text-foreground">
                  {motivoLabel}
                </label>
                <Textarea
                  id={`${id}-motivo`}
                  value={motivo}
                  disabled={busy}
                  maxLength={500}
                  aria-describedby={`${id}-help`}
                  onChange={(event) => setMotivo(event.target.value)}
                  className="mt-2"
                />
                <p id={`${id}-help`} className="mt-1 text-xs text-muted-foreground">
                  {IMAGENS_PRODUTO_MOTIVO_HELP}
                </p>
              </div>
              {confirmacaoLabel && (
                <div className="flex items-start gap-2">
                  <Checkbox
                    id={`${id}-confirmacao`}
                    checked={confirmado}
                    disabled={busy}
                    onCheckedChange={(value) => setConfirmado(value === true)}
                    className="mt-0.5"
                  />
                  <label htmlFor={`${id}-confirmacao`} className="text-sm text-foreground">
                    {confirmacaoLabel}
                  </label>
                </div>
              )}
              {erro && (
                <p role="alert" className="text-sm text-destructive">
                  {erro}
                </p>
              )}
            </div>
          </AlertDialogDescription>
        </AlertDialogHeader>
        <AlertDialogFooter>
          <Button
            type="button"
            variant="ghost"
            className="min-touch"
            disabled={busy}
            onClick={() => onOpenChange(false)}
          >
            {IMAGENS_PRODUTO_CANCELAR_LABEL}
          </Button>
          <Button
            type="button"
            variant={destrutivo ? "destructive" : "default"}
            className="min-touch"
            disabled={!podeConfirmar}
            onClick={() => onConfirmar(motivo, confirmado)}
          >
            {busy && <Loader2 className="h-4 w-4 animate-spin" aria-hidden />}
            {confirmarLabel}
          </Button>
        </AlertDialogFooter>
      </AlertDialogContent>
    </AlertDialog>
  );
}

/** Rejection confirmation; rejeitar_candidato_imagem requires a non-empty reason. */
export function ConfirmarRejeicaoDialog({
  open,
  busy,
  onOpenChange,
  onConfirmar,
}: DialogoBase & { onConfirmar: (motivo: string) => void }) {
  return (
    <ConfirmarComMotivoDialog
      open={open}
      busy={busy}
      onOpenChange={onOpenChange}
      titulo={IMAGENS_PRODUTO_REJEITAR_CONFIRMAR_TITLE}
      motivoLabel={IMAGENS_PRODUTO_REJEITAR_MOTIVO_LABEL}
      confirmarLabel={IMAGENS_PRODUTO_REJEITAR_CONFIRMAR_LABEL}
      destrutivo
      onConfirmar={(motivo) => onConfirmar(motivo)}
    />
  );
}
