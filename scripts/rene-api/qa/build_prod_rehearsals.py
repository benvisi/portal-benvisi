"""Build the Production-path rehearsal for QA (one paste, always rolled back).

Writes scripts/rene-api/qa/prod_rehearsals.sql. It embeds, byte-for-byte, the real
Production artifacts and exercises them on QA inside transactions that end in
ROLLBACK, so the live QA configuration never becomes 'prod':

  A. prod_03_ativar.sql succeeds on a fresh-install look-alike (credential and audit
     tables swapped for empty ones by RENAME, no DELETE) and is refused afterwards.
  B. The 20261202_101 rollback restores the original provisioning function (same
     definition as 20261127_101, no grants) and the forward migration re-applies cleanly.
  C. The migration-ledger guard and registration statements of the Production runner.
  D. Endpoint-level disabling (phased rollout) blocks one endpoint of a scope and
     leaves a sibling endpoint of the same scope working.
  E. Atomic ledger registration: the registration statement inside a migration's own
     transaction commits with it, and a failure after it (or of the registration itself)
     rolls the migration back as well.
  F. prod_05_recovery_report.sql under simulated partial-deployment states (ledger and
     effects out of step, non-contiguous, partial, wrong name, ledger absent).

Usage:
    python -I scripts/rene-api/qa/build_prod_rehearsals.py          # (re)write
    python -I scripts/rene-api/qa/build_prod_rehearsals.py --check  # verify current
"""

from __future__ import annotations

import hashlib
import re
import sys
from pathlib import Path

RAIZ = Path(__file__).resolve().parents[3]
SAIDA = RAIZ / "scripts/rene-api/qa/prod_rehearsals.sql"


def ler(rel: str) -> str:
    return (RAIZ / rel).read_bytes().decode("utf-8").replace("\r\n", "\n")


def bloco_do(texto: str) -> str:
    ini = texto.index("do $$")
    fim = texto.index("\n$$;", ini) + len("\n$$;")
    return texto[ini:fim]


def sem_begin_commit(texto: str) -> str:
    linhas = texto.rstrip().split("\n")
    uteis = [i for i, l in enumerate(linhas) if l.strip() and not l.strip().startswith("--")]
    if linhas[uteis[0]].strip().lower() != "begin;" or linhas[uteis[-1]].strip().lower() != "commit;":
        raise SystemExit("migration/rollback must start with begin; and end with commit;")
    del linhas[uteis[-1]]
    del linhas[uteis[0]]
    return "\n".join(linhas) + "\n"


def funcao_original() -> str:
    t = ler("supabase/migrations/20261127_101_add_api_maquina_foundation.sql")
    ini = t.index("create or replace function public.api_provisionar_credencial(")
    fim = t.index("\n$$;", ini) + len("\n$$;")
    return t[ini:fim]


def literal(nome: str, texto: str) -> str:
    if "$s$" in texto:
        raise SystemExit(f"{nome} contains the literal delimiter $s$")
    # Strip carriage returns at run time: the embedded sources are LF-canonical, but a paste that
    # passed through a CRLF clipboard (e.g. PowerShell) would otherwise make byte-exact comparisons
    # against the database differ for a reason that has nothing to do with the code under test.
    return f"replace($s${texto}$s$, chr(13), '')"


SECOES_EF = r"""
-- ===== E. Atomic ledger registration (runner chunk of 20261202_101, verbatim) =====
begin;
create schema if not exists supabase_migrations;
create table supabase_migrations.schema_migrations (version text not null primary key, statements text[], name text, created_by text, idempotency_key text);
create function pg_temp.novo_ledger() returns void language plpgsql as $f$
begin
  execute format('alter table supabase_migrations.schema_migrations rename to %I', 'sm_' || replace(gen_random_uuid()::text, '-', ''));
  create table supabase_migrations.schema_migrations (version text not null primary key, statements text[], name text, created_by text, idempotency_key text);
end $f$;
create temp table t_e as select __ROLLBACK__::text as rb, __CHUNK__::text as ch;
do $t$
declare
  c_fn constant regprocedure := 'public.api_provisionar_credencial(text,text,text[],text,int,text)'::regprocedure;
  v_e text;
begin
  assert (select ambiente from public.api_config) = 'qa', 'E0 not QA';
  assert position('PRODUCAO_ESTAGIO_INICIAL' in pg_get_functiondef(c_fn)) > 0, 'E0 deployed function is not the Production-enabled one';
  assert (select length(ch) - length(replace(ch, 'insert into supabase_migrations.schema_migrations', '')) from t_e) = length('insert into supabase_migrations.schema_migrations'), 'E0 chunk does not hold exactly one registration';
  assert (select position('insert into supabase_migrations.schema_migrations' in ch) > position('create or replace function public.api_provisionar_credencial' in ch) from t_e), 'E0 registration is not after the migration body';

  -- E1: success. Old function, empty ledger, then the chunk: both change together.
  execute (select rb from t_e);
  assert position('PRODUCAO_ESTAGIO_INICIAL' in pg_get_functiondef(c_fn)) = 0, 'E1 setup: rollback did not restore the old function';
  assert not exists (select 1 from supabase_migrations.schema_migrations where version = '20261202_101'), 'E1 setup: row present';
  execute (select ch from t_e);
  assert position('PRODUCAO_ESTAGIO_INICIAL' in pg_get_functiondef(c_fn)) > 0, 'E1 migration not applied by the chunk';
  assert (select count(*) from supabase_migrations.schema_migrations where version = '20261202_101' and name = 'enable_rene_prod_provisioning' and statements is null) = 1, 'E1 registration missing or malformed';

  -- E2: an error after the registration statement (same unit of work): neither survives.
  perform pg_temp.novo_ledger();
  execute (select rb from t_e);
  begin execute (select ch from t_e) || E'\nselect 1/0;'; v_e := 'NO ERROR'; exception when division_by_zero then v_e := sqlerrm; end;
  assert v_e = 'division by zero', 'E2 error not raised: ' || v_e;
  assert position('PRODUCAO_ESTAGIO_INICIAL' in pg_get_functiondef(c_fn)) = 0, 'E2 migration survived a failure after its registration';
  assert not exists (select 1 from supabase_migrations.schema_migrations where version = '20261202_101'), 'E2 registration survived a failure';

  -- E3: the registration itself fails (ledger without the name column): the migration must not survive.
  perform pg_temp.novo_ledger();
  alter table supabase_migrations.schema_migrations rename column name to nome_x;
  execute (select rb from t_e);
  begin execute (select ch from t_e); v_e := 'NO ERROR'; exception when others then v_e := sqlerrm; end;
  assert v_e like 'column "name" of relation "schema_migrations" does not exist%', 'E3 registration did not fail as set up: ' || v_e;
  assert position('PRODUCAO_ESTAGIO_INICIAL' in pg_get_functiondef(c_fn)) = 0, 'E3 migration committed although its registration failed';
  assert (select count(*) from supabase_migrations.schema_migrations) = 0, 'E3 ledger changed';

  -- E4: the registration is idempotent inside the chunk (re-applying never duplicates the row).
  perform pg_temp.novo_ledger();
  execute (select ch from t_e); execute (select ch from t_e);
  assert (select count(*) from supabase_migrations.schema_migrations where version = '20261202_101') = 1, 'E4 duplicate registration';
  raise notice 'E ok: registration is atomic with its migration (success, later failure, registration failure)';
end $t$;
rollback;

-- ===== F. Recovery report under simulated partial-deployment states =====
begin;
create temp table t_f as select __REPORT__::text as rep, __ROLLBACK__::text as rb;
create temp table t_nomes (version text, nome text);
insert into t_nomes values __NOMES__;
create function pg_temp.rp() returns table (ord int, item text, ledger text, efeitos text, status text, detalhe text) language plpgsql as $f$
begin return query execute (select rep from t_f); end $f$;
create function pg_temp.st(p_v text) returns text language sql as $f$ select status from pg_temp.rp() where item = p_v $f$;
create function pg_temp.ver() returns text language sql as $f$ select status from pg_temp.rp() where item = 'VERDICT' $f$;
create function pg_temp.ledger(p_versoes text[]) returns void language plpgsql as $f$
begin
  if to_regclass('supabase_migrations.schema_migrations') is not null then
    execute format('alter table supabase_migrations.schema_migrations rename to %I', 'sm_' || replace(gen_random_uuid()::text, '-', ''));
  end if;
  create table supabase_migrations.schema_migrations (version text not null primary key, statements text[], name text, created_by text, idempotency_key text);
  insert into supabase_migrations.schema_migrations (version, name) select n.version, n.nome from t_nomes n where n.version = any (p_versoes);
end $f$;
create function pg_temp.ren(p_de text, p_para text) returns void language plpgsql as $f$
declare r record;
begin
  for r in select p.oid::regprocedure::text as sig from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = p_de loop
    execute format('alter function %s rename to %I', r.sig, p_para);
  end loop;
end $f$;
create schema if not exists supabase_migrations;
do $t$
declare
  c_todas constant text[] := array['20261127_101','20261130_201','20261130_301','20261130_401','20261130_501','20261201_101','20261201_201','20261201_301','20261202_101'];
  v_1_8 text[] := c_todas[1:8];
  v_def text := pg_get_functiondef('public.api_provisionar_credencial(text,text,text[],text,int,text)'::regprocedure);
begin
  assert (select ambiente from public.api_config) = 'qa', 'F0 not QA';
  assert position('PRODUCAO_ESTAGIO_INICIAL' in v_def) > 0, 'F0 deployed function is not the Production-enabled one';
  assert to_regclass('supabase_migrations.schema_migrations') is null, 'F0 a ledger already exists on QA';

  -- F1: ledger absent (checked before any ledger is created): fails closed, effects all present.
  assert pg_temp.ver() like 'ABORT: the migration ledger%', 'F1 ledger absent not aborted: ' || pg_temp.ver();
  assert (select count(*) from pg_temp.rp() where efeitos like '%/%' and split_part(split_part(efeitos, ' ', 1), '/', 1) = split_part(split_part(efeitos, ' ', 1), '/', 2) and ord < 99) = 9, 'F1 effects not all present on a fully deployed QA';

  -- F2: ledger present but empty, all effects present: only registration is missing.
  perform pg_temp.ledger(array[]::text[]);
  assert pg_temp.ver() like 'REGISTER_ONLY 20261127_101, 20261130_201, 20261130_301, 20261130_401, 20261130_501, 20261201_101, 20261201_201, 20261201_301, 20261202_101:%', 'F2 ' || pg_temp.ver();

  -- F3: fully deployed and registered.
  perform pg_temp.ledger(c_todas);
  assert pg_temp.ver() = 'ALL_APPLIED', 'F3 ' || pg_temp.ver();
  assert (select count(*) from pg_temp.rp() where status = 'OK') = 9, 'F3 statuses';

  -- F4: effects complete for 20261202_101, but its ledger row is missing (committed, registration lost).
  perform pg_temp.ledger(v_1_8);
  assert pg_temp.st('20261202_101') = 'REGISTER_ONLY' and pg_temp.ver() like 'REGISTER_ONLY 20261202_101:%', 'F4 ' || pg_temp.ver();

  -- F5: a row missing in the middle only (20261130_401 effects present): still a register-only case.
  perform pg_temp.ledger(array(select v from unnest(c_todas) v where v <> '20261130_401'));
  assert pg_temp.ver() like 'REGISTER_ONLY 20261130_401:%', 'F5 ' || pg_temp.ver();

  -- F6: registered under the wrong name.
  perform pg_temp.ledger(c_todas);
  update supabase_migrations.schema_migrations set name = 'something_else' where version = '20261130_301';
  assert pg_temp.st('20261130_301') = 'NAME_MISMATCH' and pg_temp.ver() like 'ABORT: unexpected state (20261130_301=NAME_MISMATCH)%', 'F6 ' || pg_temp.ver();

  -- F7: 20261202_101 not applied (the rollback restores the old function), ledger 1 to 8: resume point.
  execute (select rb from t_f);
  perform pg_temp.ledger(v_1_8);
  assert pg_temp.st('20261202_101') = 'MISSING' and pg_temp.ver() = 'RESUME_FROM 20261202_101', 'F7 ' || pg_temp.ver();

  -- F8: ledger claims 20261202_101 but the effect is absent.
  perform pg_temp.ledger(c_todas);
  assert pg_temp.st('20261202_101') = 'REGISTERED_NO_EFFECT' and pg_temp.ver() like 'ABORT: unexpected state (20261202_101=REGISTERED_NO_EFFECT)%', 'F8 ' || pg_temp.ver();

  -- F9: 20261201_301 (two functions, two scopes, two endpoints) also absent: resume from the earlier one.
  alter table public.api_escopos rename to api_escopos_hold;
  alter table public.api_endpoints rename to api_endpoints_hold;
  create table public.api_escopos (codigo text);
  create table public.api_endpoints (codigo text);
  insert into public.api_escopos select codigo from public.api_escopos_hold where codigo not in ('embalagens', 'treinamentos');
  insert into public.api_endpoints select codigo from public.api_endpoints_hold where codigo not in ('embalagens', 'treinamentos');
  perform pg_temp.ren('rene_embalagens', 'rene_embalagens_hold');
  perform pg_temp.ren('rene_treinamentos', 'rene_treinamentos_hold');
  perform pg_temp.ledger(c_todas[1:7]);
  assert pg_temp.st('20261201_301') = 'MISSING' and pg_temp.st('20261202_101') = 'MISSING' and pg_temp.ver() = 'RESUME_FROM 20261201_301', 'F9 ' || pg_temp.ver();

  -- F10: non-contiguous. 20261201_301 absent but 20261202_101 applied and registered: must abort, not resume.
  execute v_def;  -- re-apply the deployed (Production-enabled) definition captured at the start
  perform pg_temp.ledger(array(select v from unnest(c_todas) v where v <> '20261201_301'));
  assert pg_temp.st('20261201_301') = 'MISSING' and pg_temp.st('20261202_101') = 'OK' and pg_temp.ver() like 'ABORT: unexpected state (20261202_101=OK)%', 'F10 ' || pg_temp.ver();

  -- F11: 20261201_301 partially present (one function back): migrations are transactional, so abort.
  perform pg_temp.ren('rene_embalagens_hold', 'rene_embalagens');
  assert pg_temp.st('20261201_301') = 'PARTIAL' and pg_temp.ver() like 'ABORT: unexpected state (%20261201_301=PARTIAL%', 'F11 ' || pg_temp.ver();

  -- F12: the report itself is read-only: it must not have changed anything but our own rehearsal objects.
  assert (select count(*) from public.api_credenciais) = 3, 'F12 credentials changed';
  raise notice 'F ok: report distinguishes ALL_APPLIED, REGISTER_ONLY, RESUME_FROM and ABORT states';
end $t$;
rollback;
"""


def secoes_ef() -> str:
    from_runner = ler("scripts/rene-api/prod/rene_api_prod_migrations.sql")
    ini = from_runner.index("-- ===== BEGIN 20261202_101_enable_rene_prod_provisioning.sql =====")
    fim = from_runner.index("-- ===== END 20261202_101_enable_rene_prod_provisioning.sql =====")
    chunk = sem_begin_commit(from_runner[ini:fim])
    relatorio = ler("scripts/rene-api/prod/prod_05_recovery_report.sql")
    rollback = sem_begin_commit(ler("supabase/rollback/20261202_101_enable_rene_prod_provisioning_ROLLBACK.sql"))
    nomes = re.findall(r"\((\d+), '(\d{8}_\d{3})', '([a-z_0-9]+)', '", relatorio)
    vistos = {}
    for _, v, n in nomes:
        vistos.setdefault(v, n)
    if len(vistos) != 9:
        raise SystemExit("could not read the nine migration names from the recovery report")
    lista = ", ".join(f"('{v}', '{n}')" for v, n in vistos.items())
    return (SECOES_EF.replace("__CHUNK__", literal("chunk", chunk))
            .replace("__ROLLBACK__", literal("rollback_f", rollback))
            .replace("__REPORT__", literal("relatorio", relatorio))
            .replace("__NOMES__", lista))


def construir() -> str:
    ef = secoes_ef()
    ativar = bloco_do(ler("scripts/rene-api/prod/prod_03_ativar.sql"))
    runner = ler("scripts/rene-api/prod/rene_api_prod_migrations.sql")
    guarda = bloco_do(runner)
    ins = re.search(r"insert into supabase_migrations\.schema_migrations \(version, name\)\nselect '20261127_101'.*?;\n", runner, re.S).group(0)
    rollback = sem_begin_commit(ler("supabase/rollback/20261202_101_enable_rene_prod_provisioning_ROLLBACK.sql"))
    forward = sem_begin_commit(ler("supabase/migrations/20261202_101_enable_rene_prod_provisioning.sql"))
    original = funcao_original()

    return f"""-- René API: Production-path rehearsal on QA (generated by build_prod_rehearsals.py; do not edit).
-- One paste into the QA SQL editor (project fupdeihsucacsprunljk) ONLY. Four transactions, each
-- ending in ROLLBACK: the live QA configuration never becomes 'prod' and nothing is committed.
-- Success = no error, and the final row reads PASS. Any failed ASSERT stops the run with its label.

-- ===== A. Activation script succeeds on a fresh-install look-alike, and is then refused =====
begin;
create temp table t_ativar as select {literal("ativar", ativar)}::text as txt;
do $t$
declare
  v_txt text := (select txt from t_ativar);
  v_ok text := replace(replace(v_txt, '''NAO'';  -- set to: APROVADA', '''APROVADA'';'), '''NAO'';       -- set to: FEITO', '''FEITO'';');
  v_cfg_antes record;
  v_e text;
begin
  assert v_ok <> v_txt and v_ok like '%v_privacidade constant text := ''APROVADA''%' and v_ok like '%v_backup constant text := ''FEITO''%', 'A0 confirmation edit failed';
  assert (select ambiente from public.api_config) = 'qa', 'A0 not the QA environment';
  begin execute v_txt; v_e := 'NO ERROR'; exception when others then v_e := sqlerrm; end;
  assert v_e like 'ABORTADO: confirmations%', 'A1 inert script ran: ' || v_e;

  -- Fresh-install look-alike: swap the credential and audit tables for empty ones (RENAME only).
  alter table public.api_credenciais rename to api_credenciais_hold;
  create table public.api_credenciais (like public.api_credenciais_hold);
  alter table public.api_auditoria rename to api_auditoria_hold;
  create table public.api_auditoria (like public.api_auditoria_hold);
  update public.api_config set ambiente = 'nao_configurado' where id = 1;
  select codigo_filial, limite_sugestoes_dia into v_cfg_antes from public.api_config where id = 1;

  begin execute v_ok; v_e := 'NO ERROR'; exception when others then v_e := sqlerrm; end;
  assert v_e like 'ABORTADO: no sales rows%', 'A2 expected the sales-data guard first: ' || v_e;
  assert (select ambiente from public.api_config) = 'nao_configurado', 'A2 changed despite abort';

  insert into public.vendas_diarias_loja (codigo_filial, data_venda) values (v_cfg_antes.codigo_filial, current_date);
  execute v_ok;
  assert (select ambiente from public.api_config) = 'prod', 'A3 not activated';
  assert (select codigo_filial = v_cfg_antes.codigo_filial and limite_sugestoes_dia = v_cfg_antes.limite_sugestoes_dia from public.api_config), 'A3 other settings changed';
  assert not exists (select 1 from public.api_credenciais), 'A3 activation created a credential';

  begin execute v_ok; v_e := 'NO ERROR'; exception when others then v_e := sqlerrm; end;
  assert v_e like 'ABORTADO: ambiente is not nao_configurado%', 'A4 second activation not refused: ' || v_e;
  raise notice 'A ok: activation succeeds only from nao_configurado with confirmations, then is refused';
end $t$;
rollback;

-- ===== B. Provisioning migration rollback restores the original function; forward re-applies =====
begin;
create temp table t_b as select
  {literal("rollback", rollback)}::text as rollback_txt,
  {literal("original", original)}::text as original_txt,
  {literal("forward", forward)}::text as forward_txt;
create function pg_temp.erro_de(p_sql text) returns text language plpgsql as $f$ begin execute p_sql; return null; exception when others then return sqlerrm; end; $f$;
do $t$
declare
  c_fn constant regprocedure := 'public.api_provisionar_credencial(text,text,text[],text,int,text)'::regprocedure;
  v_novo text; v_apos_rollback text; v_apos_original text; v_apos_forward text;
begin
  assert (select ambiente from public.api_config) = 'qa', 'B0 not the QA environment';
  v_novo := md5(pg_get_functiondef(c_fn) || coalesce((select proacl::text from pg_proc where oid = c_fn), ''));
  assert position('PRODUCAO_ESTAGIO_INICIAL' in pg_get_functiondef(c_fn)) > 0, 'B0 forward migration not applied';

  execute (select rollback_txt from t_b);
  v_apos_rollback := md5(pg_get_functiondef(c_fn));
  assert position('PROVISIONAMENTO_SOMENTE_QA' in pg_get_functiondef(c_fn)) > 0 and position('PRODUCAO_ESTAGIO_INICIAL' in pg_get_functiondef(c_fn)) = 0, 'B1 rollback did not restore the QA-only guard';
  assert not has_function_privilege('anon', c_fn, 'execute') and not has_function_privilege('authenticated', c_fn, 'execute')
     and not has_function_privilege('service_role', c_fn, 'execute') and not has_function_privilege('public', c_fn, 'execute'), 'B2 privileges after rollback';
  assert exists (select 1 from pg_proc where oid = c_fn and array_to_string(proconfig, ',') like 'search_path=public, pg_temp%' and not prosecdef), 'B2 search_path or definer changed';

  -- Behaviour after rollback is the Slice 0 behaviour.
  assert pg_temp.erro_de(format('select public.api_provisionar_credencial(''rene_prod_0000bb01'', %L, array[''status''], ''t'', 3)', repeat('a', 64))) = 'PROVISIONAMENTO_SOMENTE_QA', 'B3 prod id accepted after rollback';
  update public.api_config set ambiente = 'nao_configurado' where id = 1;
  assert pg_temp.erro_de(format('select public.api_provisionar_credencial(''rene_qa_0000bb02'', %L, array[''status''], ''t'', 3)', repeat('a', 64))) = 'PROVISIONAMENTO_SOMENTE_QA', 'B3 unconfigured accepted after rollback';
  update public.api_config set ambiente = 'qa' where id = 1;
  assert public.api_provisionar_credencial('rene_qa_0000bb03', repeat('b', 64), array['status', 'catalogo'], 'rollback', 5) is not null, 'B3 QA provisioning broken after rollback';

  -- Same definition as the original Slice 0 migration text.
  execute (select original_txt from t_b);
  v_apos_original := md5(pg_get_functiondef(c_fn));
  assert v_apos_rollback = v_apos_original, 'B4 restored function differs from the 20261127_101 definition';

  -- Roll forward again: back to the exact state before the rehearsal.
  execute (select forward_txt from t_b);
  v_apos_forward := md5(pg_get_functiondef(c_fn) || coalesce((select proacl::text from pg_proc where oid = c_fn), ''));
  assert v_apos_forward = v_novo, format('B5 roll-forward differs from the deployed definition (before %s, after %s, CR in embedded forward text: %s, CR in stored definition: %s)',
    v_novo, v_apos_forward,
    length((select forward_txt from t_b)) - length(replace((select forward_txt from t_b), chr(13), '')),
    length(pg_get_functiondef(c_fn)) - length(replace(pg_get_functiondef(c_fn), chr(13), '')));
  assert pg_temp.erro_de(format('select public.api_provisionar_credencial(''rene_prod_0000bb01'', %L, array[''status''], ''t'', 3)', repeat('a', 64))) = 'IDENTIFICADOR_AMBIENTE_INCOMPATIVEL', 'B5 forward behaviour';
  raise notice 'B ok: rollback restores the original function and privileges; roll-forward is exact';
end $t$;
rollback;

-- ===== C. Migration-ledger guard and registration (runner statements, verbatim) =====
begin;
-- QA has no migration ledger. Create one with the standard Supabase shape; it exists only inside this transaction.
create schema if not exists supabase_migrations;
create table supabase_migrations.schema_migrations (version text not null primary key, statements text[], name text, created_by text, idempotency_key text);
create temp table t_c as select {literal("guarda", guarda)}::text as guarda_txt, {literal("insert", ins)}::text as insert_txt;
do $t$
declare
  v_g text := (select guarda_txt from t_c);
  v_i text := (select insert_txt from t_c);
  v_e text;
begin
  assert (select count(*) from supabase_migrations.schema_migrations) = 0, 'C0 rehearsal ledger not empty';
  -- The guard's first check is "already installed"; QA is installed, so look like a fresh install first.
  begin execute v_g; v_e := 'NO ERROR'; exception when others then v_e := sqlerrm; end;
  assert v_e like 'ABORTADO: the René API is already installed%', 'C1 installed database not refused: ' || v_e;
  alter table public.api_config rename to api_config_hold;

  begin execute v_g; v_e := 'NO ERROR'; exception when others then v_e := sqlerrm; end;
  assert v_e like 'ABORTADO: the ledger has no YYYYMMDD_NNN%', 'C2 empty ledger accepted: ' || v_e;
  insert into supabase_migrations.schema_migrations (version, name) values ('20260826120000', 'timestamp_convention_only');
  begin execute v_g; v_e := 'NO ERROR'; exception when others then v_e := sqlerrm; end;
  assert v_e like 'ABORTADO: the ledger has no YYYYMMDD_NNN%', 'C3 timestamp-only ledger accepted: ' || v_e;

  insert into supabase_migrations.schema_migrations (version, name) values ('20260720_001', 'harden_employee_login');
  execute v_g;  -- passes: manual convention present, none of the nine registered, Card #48 present

  execute v_i; execute v_i;  -- registering twice
  assert (select count(*) from supabase_migrations.schema_migrations where version = '20261127_101') = 1, 'C4 duplicate registration';
  assert (select name from supabase_migrations.schema_migrations where version = '20261127_101') = 'add_api_maquina_foundation', 'C4 name';
  assert (select statements is null from supabase_migrations.schema_migrations where version = '20261127_101'), 'C4 statements not empty (history rows carry version + name only)';
  assert (select count(*) from supabase_migrations.schema_migrations) = 3, 'C4 existing history changed';
  begin execute v_g; v_e := 'NO ERROR'; exception when others then v_e := sqlerrm; end;
  assert v_e like 'ABORTADO: one of these migration versions is already in the ledger%', 'C5 re-run not refused: ' || v_e;
  raise notice 'C ok: ledger guard fails closed, registration is exact and idempotent';
end $t$;
rollback;

-- ===== D. Endpoint-level disabling for a phased rollout =====
begin;
create function pg_temp.chamar(p_token text, p_sql text) returns jsonb language plpgsql as $f$
declare v jsonb;
begin
  perform set_config('request.headers', json_build_object('x-rene-api-key', p_token, 'user-agent', 'teste')::text, true);
  execute p_sql into v;
  return v;
end; $f$;
do $t$
declare
  c_tok constant text := 'rene_qa_0000dd01.' || repeat('F', 43);
  v_cred uuid;
  v_r jsonb;
begin
  assert (select ambiente from public.api_config) = 'qa', 'D0 not QA';
  v_cred := public.api_provisionar_credencial('rene_qa_0000dd01', public.hash_session_token(c_tok), array['status', 'vendas'], 'fase', 3);
  assert (pg_temp.chamar(c_tok, 'select public.rene_vendas_comparativo(''ano'', true, 2)') ->> 'ok')::boolean, 'D1 comparativo should work before disabling';
  update public.api_endpoints set ativo = false where codigo = 'vendas_periodo';
  v_r := pg_temp.chamar(c_tok, 'select public.rene_vendas_periodo(''hoje'')');
  assert v_r ->> 'erro' = 'ENDPOINT_INDISPONIVEL', 'D2 disabled endpoint served: ' || v_r::text;
  assert exists (select 1 from public.api_auditoria where id_credencial = v_cred and endpoint = 'vendas_periodo' and resultado = 'endpoint_indisponivel'), 'D2 not audited';
  v_r := pg_temp.chamar(c_tok, 'select public.rene_vendas_comparativo(''ano'', true, 2)');
  assert (v_r ->> 'ok')::boolean, 'D3 sibling endpoint of the same scope stopped working: ' || v_r::text;
  assert not exists (select 1 from public.api_endpoints where codigo <> 'vendas_periodo' and not ativo), 'D3 other endpoints affected';
  raise notice 'D ok: one endpoint can be disabled without touching its scope siblings';
end $t$;
rollback;
{ef}
do $t$
begin
  assert (select ambiente from public.api_config) = 'qa', 'REHEARSALS final: QA is not in the qa environment';
  assert (select count(*) from public.api_endpoints where not ativo) = 0, 'REHEARSALS final: an endpoint was left disabled';
  assert to_regclass('supabase_migrations.schema_migrations') is null, 'REHEARSALS final: rehearsal ledger left behind';
  assert to_regclass('public.api_credenciais_hold') is null and to_regclass('public.api_config_hold') is null, 'REHEARSALS final: hold tables left behind';
end $t$;

select 'PROD_REHEARSALS' as suite,
       (select ambiente from public.api_config) as ambiente_deve_ser_qa,
       (select count(*) from public.api_endpoints where not ativo) as endpoints_inativos_deve_ser_0,
       to_regclass('supabase_migrations.schema_migrations') is null as ledger_inexistente_deve_ser_true,
       to_regclass('public.api_credenciais_hold') is null and to_regclass('public.api_config_hold') is null as sem_residuos_deve_ser_true,
       case when (select ambiente from public.api_config) = 'qa'
             and (select count(*) from public.api_endpoints where not ativo) = 0
             and to_regclass('supabase_migrations.schema_migrations') is null
             and to_regclass('public.api_credenciais_hold') is null and to_regclass('public.api_config_hold') is null then 'PASS' else 'FAIL' end as resultado;
"""


def main() -> int:
    conteudo = construir()
    if "--check" in sys.argv[1:]:
        atual = SAIDA.read_text(encoding="utf-8") if SAIDA.exists() else ""
        if atual.replace("\r\n", "\n") != conteudo:
            print("STALE: rehearsal does not match its sources; rebuild it.", file=sys.stderr)
            return 1
        print(f"OK: {SAIDA.relative_to(RAIZ)} is current (sha256 {hashlib.sha256(conteudo.encode()).hexdigest()[:16]}).")
        return 0
    with open(SAIDA, "w", encoding="utf-8", newline="\n") as f:
        f.write(conteudo)
    print(f"Wrote {SAIDA.relative_to(RAIZ)} ({len(conteudo) // 1024} KB, sha256 {hashlib.sha256(conteudo.encode()).hexdigest()[:16]}).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
