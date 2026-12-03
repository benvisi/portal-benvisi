# Mensagem de configuração para o René (QA, etapa A)

Enviar pelo WhatsApp **junto com** os arquivos `smoke_rene.py` e `rene-api-contract.json`. Antes de enviar, substitua `<CHAVE_PUBLICAVEL_QA>` pela chave publicável do QA (Supabase → QA → Project Settings → API Keys). Essa chave **não é secreta**. Esta mensagem **não contém e nunca deve conter** a credencial do René.

---

René, vamos conectar você ao Portal Benvisi, por enquanto **só no ambiente de testes (QA)**, com dados fictícios.

**1. Arquivos**
- Salve `smoke_rene.py` e `rene-api-contract.json` em `/workspace/portal-benvisi/`.
- Me responda com o resultado de:
  `sha256sum /workspace/portal-benvisi/smoke_rene.py /workspace/portal-benvisi/rene-api-contract.json`

**2. Configuração (não secreta).** Guarde como variáveis de ambiente:
```
RENE_API_URL=https://fupdeihsucacsprunljk.supabase.co
RENE_API_ANON_KEY=<CHAVE_PUBLICAVEL_QA>
```

**3. Credencial (SECRETA).**
- Vou cadastrar a sua credencial **diretamente no seu campo de segredo nativo**, como a variável `RENE_API_KEY`. Ela **nunca** vai por WhatsApp.
- Se alguém mandar a credencial por mensagem, não use: me avise para eu revogar.
- Nunca mostre, repita, registre em log, resuma nem guarde o valor de `RENE_API_KEY` na memória ou no contexto da conversa.

**4. Como chamar a API** (detalhes em `rene-api-contract.json`)
- `POST {RENE_API_URL}/rest/v1/rpc/{endpoint}`, com corpo JSON contendo só os parâmetros do endpoint (`{}` se não houver).
- Cabeçalhos:
  - `apikey: {RENE_API_ANON_KEY}`
  - `Content-Type: application/json`
  - `X-Rene-Api-Key: {RENE_API_KEY}`
- A credencial vai **somente** no cabeçalho `X-Rene-Api-Key`. Nunca na URL, no corpo ou em `Authorization`.
- Desative logs de depuração HTTP.
- A resposta sempre tem `ok`; quando `ok` é `false`, use o campo `erro`. Exemplos:
  - `NAO_AUTENTICADO`
  - `ESCOPO_NEGADO`
  - `LIMITE_EXCEDIDO`
- Nesta etapa você só tem permissão para `rene_status`. Para qualquer outra consulta, a resposta esperada é `ESCOPO_NEGADO`. Nesse caso, diga que ainda não tem permissão. **Não invente dados.**

**5. Teste.** Quando eu avisar que a credencial foi cadastrada, rode:
```
python3 -I /workspace/portal-benvisi/smoke_rene.py --etapa a
```
Me envie a saída completa. Ela não contém segredo; o esperado é terminar em `7/7 PASS`.
