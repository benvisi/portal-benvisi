/* =============================================================================
   Estoque reconciliation — ORIGINAL Linx balance of the store
   =============================================================================
   Read by scripts/sync-estoque/estoque-reconciliacao.mjs. Independent of the
   Consulta de Estoque extraction (linx-query.sql), which publishes only
   product/colours with aggregate ESTOQUE > 0 and clamps negative cells.

   ONE statement, ONE scan of ESTOQUE_PRODUTOS: every row of the store comes
   back with its aggregate and all 48 size cells, so the aggregate, the cells
   and the grade labels all describe the same read (no second query that could
   see a different state).

   One row per ESTOQUE_PRODUTOS row of the branch:
     produto, cor_codigo           the group key (RTRIM-ed by the script)
     filial                        echoed back; the script rejects any row whose
                                   branch is not the expected one
     estoque_agregado              ESTOQUE_PRODUTOS.ESTOQUE (signed, the figure
                                   Linx shows as the product/colour balance)
     es1 .. es48                   ESTOQUE_PRODUTOS.ES1 .. ES48 (signed cells)
     t1 .. t48                     PRODUTOS_TAMANHOS.TAMANHO_1 .. TAMANHO_48 of
                                   the product's grade: the size label of each
                                   position, NULL/blank when the position has
                                   no label (unlabelled padding)
     desc_produto, tipo_produto, linha, grade, cor_descricao_linx
                                   descriptive fields for exception details

   Rules:
     * filter: ep.FILIAL = @filial ONLY. No ESTOQUE > 0 filter, no type filter:
       accessories and groups with a zero or negative aggregate are included.
     * `= @filial` matches 'LACOSTE SHOPPING  MANAUS' (double space) and, by
       ANSI trailing-space semantics, NOT the legacy 'LACOSTE SHOPPING MANAUS'
       (single space) branch, which holds different rows.
     * LEFT JOINs: a group without a product, colour or grade master row still
       counts toward the balance (its label columns are NULL); stock is never
       dropped because a master row is missing. The master keys are unique
       (verified: PRODUTOS.PRODUTO, PRODUTO_CORES (PRODUTO, COR_PRODUTO),
       PRODUTOS_TAMANHOS.GRADE), so the joins cannot duplicate a group; the
       script also fails the capture on any duplicate (produto, cor_codigo).
     * reserved / defective / in-transit quantities are NOT read: no source was
       identified. ESTOQUE_PRODUTOS has no such column and a name search of
       INFORMATION_SCHEMA (2026-12-07) found no table or column about reserved,
       defective or in-transit stock. They are reported unavailable (unknown),
       never zero.
   ============================================================================= */
SELECT
    RTRIM(ep.PRODUTO)            AS produto,
    RTRIM(ep.COR_PRODUTO)        AS cor_codigo,
    RTRIM(ep.FILIAL)             AS filial,
    ep.ESTOQUE                   AS estoque_agregado,
    ep.ES1  AS es1,  ep.ES2  AS es2,  ep.ES3  AS es3,  ep.ES4  AS es4,
    ep.ES5  AS es5,  ep.ES6  AS es6,  ep.ES7  AS es7,  ep.ES8  AS es8,
    ep.ES9  AS es9,  ep.ES10 AS es10, ep.ES11 AS es11, ep.ES12 AS es12,
    ep.ES13 AS es13, ep.ES14 AS es14, ep.ES15 AS es15, ep.ES16 AS es16,
    ep.ES17 AS es17, ep.ES18 AS es18, ep.ES19 AS es19, ep.ES20 AS es20,
    ep.ES21 AS es21, ep.ES22 AS es22, ep.ES23 AS es23, ep.ES24 AS es24,
    ep.ES25 AS es25, ep.ES26 AS es26, ep.ES27 AS es27, ep.ES28 AS es28,
    ep.ES29 AS es29, ep.ES30 AS es30, ep.ES31 AS es31, ep.ES32 AS es32,
    ep.ES33 AS es33, ep.ES34 AS es34, ep.ES35 AS es35, ep.ES36 AS es36,
    ep.ES37 AS es37, ep.ES38 AS es38, ep.ES39 AS es39, ep.ES40 AS es40,
    ep.ES41 AS es41, ep.ES42 AS es42, ep.ES43 AS es43, ep.ES44 AS es44,
    ep.ES45 AS es45, ep.ES46 AS es46, ep.ES47 AS es47, ep.ES48 AS es48,
    pt.TAMANHO_1  AS t1,  pt.TAMANHO_2  AS t2,  pt.TAMANHO_3  AS t3,  pt.TAMANHO_4  AS t4,
    pt.TAMANHO_5  AS t5,  pt.TAMANHO_6  AS t6,  pt.TAMANHO_7  AS t7,  pt.TAMANHO_8  AS t8,
    pt.TAMANHO_9  AS t9,  pt.TAMANHO_10 AS t10, pt.TAMANHO_11 AS t11, pt.TAMANHO_12 AS t12,
    pt.TAMANHO_13 AS t13, pt.TAMANHO_14 AS t14, pt.TAMANHO_15 AS t15, pt.TAMANHO_16 AS t16,
    pt.TAMANHO_17 AS t17, pt.TAMANHO_18 AS t18, pt.TAMANHO_19 AS t19, pt.TAMANHO_20 AS t20,
    pt.TAMANHO_21 AS t21, pt.TAMANHO_22 AS t22, pt.TAMANHO_23 AS t23, pt.TAMANHO_24 AS t24,
    pt.TAMANHO_25 AS t25, pt.TAMANHO_26 AS t26, pt.TAMANHO_27 AS t27, pt.TAMANHO_28 AS t28,
    pt.TAMANHO_29 AS t29, pt.TAMANHO_30 AS t30, pt.TAMANHO_31 AS t31, pt.TAMANHO_32 AS t32,
    pt.TAMANHO_33 AS t33, pt.TAMANHO_34 AS t34, pt.TAMANHO_35 AS t35, pt.TAMANHO_36 AS t36,
    pt.TAMANHO_37 AS t37, pt.TAMANHO_38 AS t38, pt.TAMANHO_39 AS t39, pt.TAMANHO_40 AS t40,
    pt.TAMANHO_41 AS t41, pt.TAMANHO_42 AS t42, pt.TAMANHO_43 AS t43, pt.TAMANHO_44 AS t44,
    pt.TAMANHO_45 AS t45, pt.TAMANHO_46 AS t46, pt.TAMANHO_47 AS t47, pt.TAMANHO_48 AS t48,
    RTRIM(p.DESC_PRODUTO)        AS desc_produto,
    RTRIM(p.TIPO_PRODUTO)        AS tipo_produto,
    RTRIM(p.LINHA)               AS linha,
    RTRIM(p.GRADE)               AS grade,
    RTRIM(pc.DESC_COR_PRODUTO)   AS cor_descricao_linx
FROM ESTOQUE_PRODUTOS ep
LEFT JOIN PRODUTOS p
       ON p.PRODUTO = ep.PRODUTO
LEFT JOIN PRODUTO_CORES pc
       ON pc.PRODUTO = ep.PRODUTO
      AND pc.COR_PRODUTO = ep.COR_PRODUTO
LEFT JOIN PRODUTOS_TAMANHOS pt
       ON pt.GRADE = p.GRADE
WHERE ep.FILIAL = @filial
ORDER BY ep.PRODUTO, ep.COR_PRODUTO;
