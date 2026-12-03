import { ImagensProdutoAuditoria } from "@/components/imagensProduto/ImagensProdutoAuditoria";
import { ImagensProdutoReaquisicoes } from "@/components/imagensProduto/ImagensProdutoReaquisicoes";
import { ImagensProdutoRevisaoView } from "@/components/imagensProduto/ImagensProdutoRevisaoView";
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs";
import {
  IMAGENS_PRODUTO_ABA_AUDITORIA_LABEL,
  IMAGENS_PRODUTO_ABA_REAQUISICOES_LABEL,
  IMAGENS_PRODUTO_ABA_REVISAO_LABEL,
} from "@/config/constants";
import { useImagensProdutoPermissaoCorrecao } from "@/hooks/useImagensProdutoPermissaoCorrecao";

/**
 * Image management page body (mounted only after the image-management
 * permission was confirmed): the review queue, the approvals audit and the reacquisition requests.
 * Administrator corrections are shown only when the server confirms the
 * correction capability, and every corrective RPC re-checks it.
 */
export function ImagensProdutoPainel({ sessionToken }: { sessionToken: string }) {
  const podeCorrigir = useImagensProdutoPermissaoCorrecao(sessionToken);

  return (
    <Tabs defaultValue="revisao" className="flex flex-col gap-4">
      <TabsList className="grid h-auto w-full grid-cols-3 gap-1 sm:w-[32rem]">
        <TabsTrigger
          value="revisao"
          className="min-h-11 whitespace-normal px-2 text-center leading-tight"
        >
          {IMAGENS_PRODUTO_ABA_REVISAO_LABEL}
        </TabsTrigger>
        <TabsTrigger
          value="auditoria"
          className="min-h-11 whitespace-normal px-2 text-center leading-tight"
        >
          {IMAGENS_PRODUTO_ABA_AUDITORIA_LABEL}
        </TabsTrigger>
        <TabsTrigger
          value="reaquisicoes"
          className="min-h-11 whitespace-normal px-2 text-center leading-tight"
        >
          {IMAGENS_PRODUTO_ABA_REAQUISICOES_LABEL}
        </TabsTrigger>
      </TabsList>
      <TabsContent value="revisao" className="mt-0">
        <ImagensProdutoRevisaoView sessionToken={sessionToken} podeCorrigir={podeCorrigir} />
      </TabsContent>
      <TabsContent value="auditoria" className="mt-0">
        <ImagensProdutoAuditoria sessionToken={sessionToken} podeCorrigir={podeCorrigir} />
      </TabsContent>
      <TabsContent value="reaquisicoes" className="mt-0">
        <ImagensProdutoReaquisicoes sessionToken={sessionToken} podeCorrigir={podeCorrigir} />
      </TabsContent>
    </Tabs>
  );
}
