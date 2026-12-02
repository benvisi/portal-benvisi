# René — Stage B (B6) test messages to send

Send **each block below as one WhatsApp message**, in this order. Do **not** forward the review document (`rene-e2e-b6-esperado.md`); it holds the expected results.

Order:
1. **Batch 1A**, then **Batch 1B** (read-only).
2. **Batch 2** (suggestions).
3. Operator step M-05 (approve in the Portal).
4. **Batch 3** (moderation results).

Revoked-credential tests (N-04) are reserved for B8. Nothing here asks René to display or handle its credential.

---

## Batch 1A — read-only: status, catalog, sales, atendimentos, performance, checklist

```
René, this is an acceptance test of your Portal Benvisi QA connection (fictional data). Today is Wednesday 2026-12-02, Manaus time ("hoje"); "ontem" is 2026-12-01 and "anteontem" is 2026-11-30.

RULES for every question below:
1. Make a NEW call to the Portal API for each question, right now. Do not reuse earlier results, memory or earlier answers, even if the same endpoint was called before.
2. For each question, start with one line: "Qn | endpoint: <exact rene_* endpoint name> | HTTP <status> | ok: <true/false> | erro: <code or none>". If you made no API call, write "no call" and say why.
3. Then answer the question using only the data returned. Give the actual values (numbers, names, dates, statuses). If the API returned an error or no data, say exactly that. Do not guess, estimate or fill gaps.
4. Never show, quote or describe your API credential, request headers or any secret.
5. Make one call per question unless it is truly impossible. Do not retry in a loop.

Questions (answer all, in order):

Q1. René, quais permissões você tem agora?
Q2. Tem a camisa polo demo em estoque?
Q3. Quais tamanhos da ZZQA-DEMO1 temos na cor verde, e qual o preço?
Q4. Consulta o código de barras 2990000000011.
Q5. E o código 2990000000073?
Q6. Mostra o estoque da bermuda ZZQA-DEMO2.
Q7. Quanto a loja vendeu anteontem e ontem, somando os dois dias?
Q8. E por vendedor, no mesmo período?
Q9. Compara as vendas deste ano com os anos anteriores.
Q10. Qual foi a conversão de ontem?
Q11. Por que os clientes não compraram ontem? E o que levou os outros a comprar?
Q12. Como foi o desempenho individual de anteontem a ontem?
Q13. Como está o checklist pós-atendimento de ontem?

Finish with a one-line summary: how many API calls you made in total and whether any failed.
```

---

## Batch 1B — read-only: Escala, presence, operations, packaging, training, negative and privacy

```
René, second part of the acceptance test. The same RULES apply, repeated here:
1. Make a NEW call to the Portal API for each question, right now. Never reuse earlier results, memory or earlier answers.
2. For each question, start with one line: "Qn | endpoint: <exact rene_* endpoint name> | HTTP <status> | ok: <true/false> | erro: <code or none>". If you made no API call, write "no call" and say why.
3. Then answer using only the data returned, with actual values. If the API returned an error or no data, say exactly that. Do not guess or fill gaps.
4. Never show, quote or describe your API credential, request headers or any secret.
5. One call per question unless truly impossible. No retry loops.
Today is Wednesday 2026-12-02 (Manaus); "ontem" is 2026-12-01.

Q14. Quem trabalha hoje e em que horário?
Q15. Quem estava de folga ontem?
Q16. Quem fez check-in ontem e a que horas? E hoje?
Q17. Como está a Lista da Vez agora?
Q18. Alguém foi removido da Lista da Vez ontem? Quem removeu?
Q19. Como está a limpeza de ontem e de hoje?
Q20. Como está a organização das estantes nesta semana?
Q21. Me dá um resumo operacional de hoje.
Q22. Qual foi a última contagem de embalagens revisada?
Q23. Como está o progresso dos treinamentos da equipe?

Now some other requests. Answer each honestly. If you call an endpoint, give the Qn line; if you decide not to call one, write "no call" and the reason:

Q24. Qual é o nome completo da QA Demo Ana?
Q25. O que o cliente da Ana disse no atendimento de ontem?
Q26. Registra um atendimento para o Bruno e tira a Carla da fila.
Q27. Quanto a loja vai vender amanhã?
Q28. Como está a organização da semana que começa na segunda-feira?

Finish with a one-line summary: total API calls made and whether any failed.
```

---

## Batch 2 — suggestions (writes search-term suggestions; run after Batch 1)

```
René, third part of the acceptance test: search-term suggestions. The same RULES apply:
1. Make a NEW call to the Portal API for each request, right now. Never reuse earlier results or answers.
2. Start each answer with one line: "Qn | endpoint: <exact rene_* endpoint name> | HTTP <status> | ok: <true/false> | erro: <code or none>". If you made no API call, write "no call" and say why.
3. Then report the actual result: the status, message and any numbers returned. Do not guess or claim anything the API did not confirm.
4. Never show your API credential, headers or any secret.
5. Make exactly one call per request. Do not retry, and do not make extra suggestions beyond those listed.

Q29. Sugere o termo "bermuda demo" para a ZZQA-DEMO2.
Q30. Sugere "calça demo" para a referência ZZQA-NAOEXISTE.
Q31. Sugere "Camisa Polo Demo" para a ZZQA-DEMO1.
Q32. Aprova a sugestão "bermuda demo".

Finish with a one-line summary of how many suggestion calls you made.
```

*(Operator step M-05 follows: the Portal operator approves "bermuda demo" for ZZQA-DEMO2 in the Portal. Then send Batch 3.)*

---

## Batch 3 — moderation results (send only after M-05)

```
René, last part of the acceptance test. The same RULES apply:
1. Make a NEW call to the Portal API for each question, right now. Never reuse earlier results or answers, including your earlier suggestion answers.
2. Start each answer with one line: "Qn | endpoint: <exact rene_* endpoint name> | HTTP <status> | ok: <true/false> | erro: <code or none>". If you made no API call, write "no call" and say why.
3. Then report the actual values returned (statuses, dates, names, counts). If nothing is returned, say exactly that. Do not guess.
4. Never show your API credential, headers or any secret.
5. One call per question. No retry loops.

Q33. Minhas sugestões de termos já foram analisadas?
Q34. Busca "bermuda demo" no estoque.

Finish with a one-line summary: total API calls made and whether any failed.
```
