"""Build the Production-path rehearsal for QA (one paste, always rolled back).

Writes scripts/rene-api/qa/prod_rehearsals.sql. It embeds, byte-for-byte, the real
Production artifacts and exercises them on QA inside transactions that end in
ROLLBACK, so the live QA configuration never becomes 'prod':

  A. prod_03_ativar.sql succeeds on a fresh-install look-alike (credential and audit
     tables swapped for empty ones by RENAME, no DELETE) and is refused afterwards.
  B. The 20261202_101 rollback restores the original provisioning function (same
     definition as 20261127_101, no grants) and the forward migration re-applies cleanly.
  C. The migration-ledger guard (pinned baseline, newer releases, edits, missing rows, collisions) and the
     registration statements of the Production runner, on a representative 14-digit ledger.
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
sys.path.insert(0, str(RAIZ / "scripts/rene-api/prod"))
import ledger_versions as lv  # noqa: E402
sys.path.insert(0, str(RAIZ / "scripts/rene-api/qa"))
import build_qa_reconcile as reconciliacao  # noqa: E402  (single source of truth for ledger versions and names)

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


FORMA = 'version text not null primary key, statements text[], name text, created_by text, idempotency_key text unique, rollback text[]'

# A representative slice of Production's real ledger (read-only on 2026-12-03): the old manual
# convention, legacy names without a prefix, 14-digit timestamps, and Card #48 / Card #10 rows.
SEMENTE_LINHAS = [
    ('20260720_001', 'harden_employee_login'),
    ('20261102021925', '20261002_101_add_funcionario_codigo_vendedor_linx'),
    ('20261105032347', 'add_produto_imagem_publicacao_retry_limits'),
    ('20261106184158', 'add_listar_cores_estoque_sem_imagem'),
    ('20261130153039', 'escala_feriado_fechado_e_configuracao_dezembro_2026'),
    ('20261130221109', '20261125_001_add_estoque_barcodes'),
    ('20261201000001', '20261127_001_add_observador_role'),
    ('20261201000002', '20261130_101_exclude_observador_from_escala_periodo'),
    ('20261203000001', '20261201_001_add_produto_imagem_aprovacao_automatica'),
    ('20261203000002', '20261201_002_add_produto_imagem_correcao_admin'),
    ('20261203000003', '20261201_003_add_listar_publicacoes_imagem_esgotadas'),
    ('20261203000004', '20261201_004_add_cancelamento_reaquisicao_imagem'),
]

HELPERS_LEDGER = r"""create schema if not exists supabase_migrations;
create function pg_temp.novo_ledger(p_sem text default null) returns void language plpgsql as $f$
begin
  if to_regclass('supabase_migrations.schema_migrations') is not null then
    execute format('alter table supabase_migrations.schema_migrations rename to %I', 'sm_' || replace(gen_random_uuid()::text, '-', ''));
  end if;
  create table supabase_migrations.schema_migrations (__FORMA__);
  insert into supabase_migrations.schema_migrations (version, name)
  select s.version, s.name from (values __SEMENTE__) s(version, name) where s.version is distinct from p_sem;
end $f$;
create function pg_temp.erro(p_sql text) returns text language plpgsql as $f$
begin execute p_sql; return 'NO ERROR'; exception when others then return sqlerrm; end $f$;
"""

SECAO_C = r"""
-- ===== C. Ledger guard (pinned baseline, collisions) and registration (runner text, verbatim) =====
-- The ledger is a representative slice of Production's real one: manual-convention row, legacy names, 14-digit
-- versions, Card #48 and Card #10 rows, and Production's extra column and unique constraint.
begin;
__HELPERS__
select pg_temp.novo_ledger();
create function pg_temp.gb(p_g text) returns text language plpgsql as $f$
declare v_n bigint; v_max text; v_dig text;
begin
  select count(*), max(version collate "C"), __DIGEST__ into v_n, v_max, v_dig from supabase_migrations.schema_migrations;
  return replace(replace(replace(p_g, 'distinct from __ROWS__ or', 'distinct from ' || v_n || ' or'), '''__MAX__''', quote_literal(v_max)), '''__DIG__''', quote_literal(v_dig));
end $f$;
create temp table t_c as select __GUARDA__::text as guarda_txt, __INS__::text as insert_txt;
do $t$
declare
  v_g text := (select guarda_txt from t_c);
  v_i text := (select insert_txt from t_c);
  v_e text; v_n bigint; v_dig text; v_seed_dig text;
begin
  assert (select count(*) from supabase_migrations.schema_migrations) = __NSEMENTE__, 'C0 seed';
  assert position('distinct from __ROWS__ or' in v_g) > 0 and position('''__MAX__''' in v_g) > 0 and position('''__DIG__''' in v_g) > 0, 'C0 pinned baseline literals not found in the runner guard';
  select __DIGEST__ into v_seed_dig from supabase_migrations.schema_migrations;
  assert v_seed_dig <> '__DIG__', 'C0 the representative ledger must differ from the pinned Production baseline';

  -- C1: the guard's first check: an installed database is refused.
  assert pg_temp.erro(v_g) like 'ABORTADO: the René API is already installed%', 'C1 installed database not refused: ' || pg_temp.erro(v_g);
  alter table public.api_config rename to api_config_hold;

  -- C2: the unmodified guard (pinned to Production's baseline) refuses a ledger that is not that baseline.
  v_e := pg_temp.erro(v_g);
  assert v_e like 'ABORTADO: the migration ledger is not the pinned baseline%', 'C2 other ledger accepted: ' || v_e;

  -- C3: with the baseline pinned to this representative ledger (the three literals replaced), the guard passes.
  assert pg_temp.erro(pg_temp.gb(v_g)) = 'NO ERROR', 'C3 guard refused a ledger equal to its baseline: ' || pg_temp.erro(pg_temp.gb(v_g));

  -- C4: another release registered after the baseline was read: refused, nothing is renumbered.
  insert into supabase_migrations.schema_migrations (version, name) values ('20261205000001', 'another_release_after_the_baseline');
  v_e := pg_temp.erro(replace(replace(replace(v_g, 'distinct from __ROWS__ or', 'distinct from ' || __NSEMENTE__ || ' or'), '''__MAX__''', '''20261203000004'''), '''__DIG__''', quote_literal(v_seed_dig)));
  assert v_e like 'ABORTADO: the migration ledger is not the pinned baseline%', 'C4 a newer release was not detected: ' || v_e;

  -- C5: history rewritten (a name changed) with the same row count and latest version: the digest catches it.
  perform pg_temp.novo_ledger();
  update supabase_migrations.schema_migrations set name = 'edited_by_hand' where version = '20261201000002';
  v_e := pg_temp.erro(replace(replace(replace(v_g, 'distinct from __ROWS__ or', 'distinct from ' || __NSEMENTE__ || ' or'), '''__MAX__''', '''20261203000004'''), '''__DIG__''', quote_literal(v_seed_dig)));
  assert v_e like 'ABORTADO: the migration ledger is not the pinned baseline%', 'C5 an edited name was not detected: ' || v_e;

  -- C6: a row missing.
  perform pg_temp.novo_ledger('20261201000001');
  v_e := pg_temp.erro(replace(replace(replace(v_g, 'distinct from __ROWS__ or', 'distinct from ' || __NSEMENTE__ || ' or'), '''__MAX__''', '''20261203000004'''), '''__DIG__''', quote_literal(v_seed_dig)));
  assert v_e like 'ABORTADO: the migration ledger is not the pinned baseline%', 'C6 a missing row was not detected: ' || v_e;

  -- C7/C8: a René version or name already present, with the baseline re-pinned to include it: refused.
  perform pg_temp.novo_ledger();
  insert into supabase_migrations.schema_migrations (version, name) values ('__V1__', 'unrelated_name');
  v_e := pg_temp.erro(pg_temp.gb(v_g));
  assert v_e like 'ABORTADO: a René migration version or name is already in the ledger%', 'C7 version collision not refused: ' || v_e;
  perform pg_temp.novo_ledger();
  insert into supabase_migrations.schema_migrations (version, name) values ('20261204999999', '__N1__');
  v_e := pg_temp.erro(pg_temp.gb(v_g));
  assert v_e like 'ABORTADO: a René migration version or name is already in the ledger%', 'C8 name collision not refused: ' || v_e;

  -- C9: no ledger at all.
  perform pg_temp.novo_ledger();
  execute format('alter table supabase_migrations.schema_migrations rename to %I', 'sm_' || replace(gen_random_uuid()::text, '-', ''));
  v_e := pg_temp.erro(v_g);
  assert v_e like 'ABORTADO: migration ledger not found%', 'C9 absent ledger not refused: ' || v_e;

  -- C10: the registration statements: exact row, existing history untouched, a second run refused.
  perform pg_temp.novo_ledger();
  execute v_i;
  assert (select count(*) from supabase_migrations.schema_migrations) = __NSEMENTE__ + 1, 'C10 row count';
  assert (select count(*) from supabase_migrations.schema_migrations where version = '__V1__' and name = '__N1__' and statements is null and created_by is null and idempotency_key is null) = 1, 'C10 registration missing or malformed (history rows carry version + name only)';
  select __DIGEST__ into v_dig from supabase_migrations.schema_migrations where version <> '__V1__';
  assert v_dig = v_seed_dig, 'C10 existing history changed';
  v_e := pg_temp.erro(v_i);
  assert v_e like 'ABORTADO: ledger already holds version __V1__%', 'C10 second registration not refused: ' || v_e;
  assert (select count(*) from supabase_migrations.schema_migrations) = __NSEMENTE__ + 1, 'C10 row count after the refused second run';
  raise notice 'C ok: guard pins the ledger baseline, refuses newer releases, edits, missing rows, collisions and an absent ledger; registration is exact and strict';
end $t$;
rollback;
"""

SECOES_EF = r"""
-- ===== E. Atomic ledger registration (runner chunk of 20261202_101, verbatim) =====
begin;
__HELPERS__
select pg_temp.novo_ledger();
create temp table t_e as select __ROLLBACK__::text as rb, __CHUNK__::text as ch;
do $t$
declare
  c_fn constant regprocedure := 'public.api_provisionar_credencial(text,text,text[],text,int,text)'::regprocedure;
  v_e text; v_dig text; v_seed_dig text;
begin
  assert (select ambiente from public.api_config) = 'qa', 'E0 not QA';
  assert position('PRODUCAO_ESTAGIO_INICIAL' in pg_get_functiondef(c_fn)) > 0, 'E0 deployed function is not the Production-enabled one';
  assert (select length(ch) - length(replace(ch, 'insert into supabase_migrations.schema_migrations', '')) from t_e) = length('insert into supabase_migrations.schema_migrations'), 'E0 chunk does not hold exactly one registration';
  assert (select position('insert into supabase_migrations.schema_migrations' in ch) > position('create or replace function public.api_provisionar_credencial' in ch) from t_e), 'E0 registration is not after the migration body';
  select __DIGEST__ into v_seed_dig from supabase_migrations.schema_migrations;

  -- E1: success. Old function, seeded 14-digit ledger, then the chunk: both change together.
  execute (select rb from t_e);
  assert position('PRODUCAO_ESTAGIO_INICIAL' in pg_get_functiondef(c_fn)) = 0, 'E1 setup: rollback did not restore the old function';
  execute (select ch from t_e);
  assert position('PRODUCAO_ESTAGIO_INICIAL' in pg_get_functiondef(c_fn)) > 0, 'E1 migration not applied by the chunk';
  assert (select count(*) from supabase_migrations.schema_migrations where version = '__V9__' and name = '__N9__' and statements is null) = 1, 'E1 registration missing or malformed';
  select __DIGEST__ into v_dig from supabase_migrations.schema_migrations where version <> '__V9__';
  assert v_dig = v_seed_dig, 'E1 existing history changed';

  -- E2: an error after the registration statement (same unit of work): neither survives.
  perform pg_temp.novo_ledger();
  execute (select rb from t_e);
  begin execute (select ch from t_e) || E'\nselect 1/0;'; v_e := 'NO ERROR'; exception when division_by_zero then v_e := sqlerrm; end;
  assert v_e = 'division by zero', 'E2 error not raised: ' || v_e;
  assert position('PRODUCAO_ESTAGIO_INICIAL' in pg_get_functiondef(c_fn)) = 0, 'E2 migration survived a failure after its registration';
  assert not exists (select 1 from supabase_migrations.schema_migrations where version = '__V9__'), 'E2 registration survived a failure';

  -- E3: the registration itself fails (ledger without the name column): the migration must not survive.
  perform pg_temp.novo_ledger();
  alter table supabase_migrations.schema_migrations rename column name to nome_x;
  execute (select rb from t_e);
  v_e := pg_temp.erro((select ch from t_e));
  assert v_e like 'column "name"%does not exist%', 'E3 registration did not fail as set up: ' || v_e;
  assert position('PRODUCAO_ESTAGIO_INICIAL' in pg_get_functiondef(c_fn)) = 0, 'E3 migration committed although its registration failed';
  assert (select count(*) from supabase_migrations.schema_migrations) = __NSEMENTE__, 'E3 ledger changed';

  -- E4: the version is already registered (under another name): the chunk raises and the migration rolls back.
  perform pg_temp.novo_ledger();
  insert into supabase_migrations.schema_migrations (version, name) values ('__V9__', 'registered_by_someone_else');
  execute (select rb from t_e);
  v_e := pg_temp.erro((select ch from t_e));
  assert v_e like 'ABORTADO: ledger already holds version __V9__%', 'E4 version collision not refused: ' || v_e;
  assert position('PRODUCAO_ESTAGIO_INICIAL' in pg_get_functiondef(c_fn)) = 0, 'E4 migration survived a ledger collision';
  assert (select count(*) from supabase_migrations.schema_migrations) = __NSEMENTE__ + 1, 'E4 ledger changed';

  -- E5: the name is already registered (under another version): same outcome.
  perform pg_temp.novo_ledger();
  insert into supabase_migrations.schema_migrations (version, name) values ('20261204999999', '__N9__');
  execute (select rb from t_e);
  v_e := pg_temp.erro((select ch from t_e));
  assert v_e like 'ABORTADO: ledger already holds version __V9__ or name __N9__%', 'E5 name collision not refused: ' || v_e;
  assert position('PRODUCAO_ESTAGIO_INICIAL' in pg_get_functiondef(c_fn)) = 0, 'E5 migration survived a ledger collision';

  -- E6: running the chunk twice never duplicates the row: the second run is refused and changes nothing.
  perform pg_temp.novo_ledger();
  execute (select rb from t_e);
  execute (select ch from t_e);
  v_e := pg_temp.erro((select ch from t_e));
  assert v_e like 'ABORTADO: ledger already holds version __V9__%', 'E6 second run not refused: ' || v_e;
  assert (select count(*) from supabase_migrations.schema_migrations where version = '__V9__') = 1, 'E6 duplicate registration';
  raise notice 'E ok: registration is atomic with its migration (success, later failure, registration failure) and refuses collisions';
end $t$;
rollback;

-- ===== F. Recovery report under simulated partial-deployment states =====
begin;
__HELPERS__
create temp table t_f as select __REPORT__::text as rep, __ROLLBACK__::text as rb;
create temp table t_nomes (arquivo text, lver text, nome text);
insert into t_nomes values __NOMES__;
create function pg_temp.rp() returns table (ord int, item text, ledger text, efeitos text, status text, detalhe text) language plpgsql as $f$
begin return query execute (select rep from t_f); end $f$;
create function pg_temp.st(p_v text) returns text language sql as $f$ select status from pg_temp.rp() where item = p_v $f$;
create function pg_temp.ver() returns text language sql as $f$ select status from pg_temp.rp() where item = 'VERDICT' $f$;
-- A representative ledger plus the registrations of the given migration files (by file prefix).
create function pg_temp.ledger(p_arquivos text[]) returns void language plpgsql as $f$
begin
  perform pg_temp.novo_ledger();
  insert into supabase_migrations.schema_migrations (version, name) select n.lver, n.nome from t_nomes n where n.arquivo = any (p_arquivos);
end $f$;
create function pg_temp.ren(p_de text, p_para text) returns void language plpgsql as $f$
declare r record;
begin
  for r in select p.oid::regprocedure::text as sig from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = p_de loop
    execute format('alter function %s rename to %I', r.sig, p_para);
  end loop;
end $f$;
select pg_temp.novo_ledger();
-- QA still has the pre-amendment foundation: apply the Assistente guard (copied from 20261127_101) inside this
-- rolled-back transaction so the recovery report sees a fully deployed Production-like state.
__RECONCILE__
do $t$
declare
  c_todas constant text[] := array[__ARQUIVOS_ARRAY__];
  v_1_8 text[] := c_todas[1:8];
  v_1_9 text[] := c_todas[1:9];
  v_marca text := 'comment on function public.api_bloquear_identidade_maquina() is ' || quote_literal(obj_description('public.api_bloquear_identidade_maquina()'::regprocedure, 'pg_proc'));
  v_def text := pg_get_functiondef('public.api_provisionar_credencial(text,text,text[],text,int,text)'::regprocedure);
  -- The report must leave the credentials exactly as it found them (compared at the end, F13).
  v_cred0 bigint := (select count(*) from public.api_credenciais);
begin
  assert (select ambiente from public.api_config) = 'qa', 'F0 not QA';
  assert position('PRODUCAO_ESTAGIO_INICIAL' in v_def) > 0, 'F0 deployed function is not the Production-enabled one';
  assert to_regclass('supabase_migrations.schema_migrations') is not null and (select count(*) from supabase_migrations.schema_migrations) = __NSEMENTE__, 'F0 representative ledger';

  -- F1: ledger absent: fails closed, effects all present.
  execute format('alter table supabase_migrations.schema_migrations rename to %I', 'sm_' || replace(gen_random_uuid()::text, '-', ''));
  assert pg_temp.ver() like 'ABORT: the migration ledger%', 'F1 ledger absent not aborted: ' || pg_temp.ver();
  assert (select count(*) from pg_temp.rp() where efeitos like '%/%' and split_part(split_part(efeitos, ' ', 1), '/', 1) = split_part(split_part(efeitos, ' ', 1), '/', 2) and ord < 99) = 10, 'F1 effects not all present on a fully deployed QA';

  -- F2: ledger present (representative, none of the ten), all effects present: only registration is missing.
  perform pg_temp.ledger(array[]::text[]);
  assert pg_temp.ver() like 'REGISTER_ONLY __ARQUIVOS_LISTA__:%', 'F2 ' || pg_temp.ver();
  assert (select ledger from pg_temp.rp() where item = '__A1__') = 'not registered (__V1__)', 'F2 ledger column: ' || (select ledger from pg_temp.rp() where item = '__A1__');

  -- F3: fully deployed and registered under the fixed 14-digit versions.
  perform pg_temp.ledger(c_todas);
  assert pg_temp.ver() = 'ALL_APPLIED', 'F3 ' || pg_temp.ver();
  assert (select count(*) from pg_temp.rp() where status = 'OK') = 10, 'F3 statuses';
  assert (select ledger from pg_temp.rp() where item = '__A1__') = 'registered __V1__', 'F3 ledger column';

  -- F3b: another Portal release registered later does not disturb the report.
  insert into supabase_migrations.schema_migrations (version, name) values ('20261205000001', 'another_release');
  assert pg_temp.ver() = 'ALL_APPLIED', 'F3b unrelated later row changed the verdict: ' || pg_temp.ver();

  -- F4: effects complete for the last migration (20261203_101), but its ledger row is missing (committed, registration lost).
  perform pg_temp.ledger(v_1_9);
  assert pg_temp.st('__A10__') = 'REGISTER_ONLY' and pg_temp.ver() like 'REGISTER_ONLY __A10__:%', 'F4 ' || pg_temp.ver();

  -- F5: a row missing in the middle only (20261130_401 effects present): still a register-only case.
  perform pg_temp.ledger(array(select v from unnest(c_todas) v where v <> '20261130_401'));
  assert pg_temp.ver() like 'REGISTER_ONLY 20261130_401:%', 'F5 ' || pg_temp.ver();

  -- F6: registered under the wrong name; F6b: the right name under another version.
  perform pg_temp.ledger(c_todas);
  update supabase_migrations.schema_migrations set name = 'something_else' where version = (select lver from t_nomes where arquivo = '20261130_301');
  assert pg_temp.st('20261130_301') = 'NAME_MISMATCH' and pg_temp.ver() like 'ABORT: unexpected state (20261130_301=NAME_MISMATCH)%', 'F6 ' || pg_temp.ver();
  perform pg_temp.ledger(c_todas);
  update supabase_migrations.schema_migrations set version = '20261204555555' where version = (select lver from t_nomes where arquivo = '20261130_301');
  assert pg_temp.st('20261130_301') = 'VERSION_MISMATCH' and pg_temp.ver() like 'ABORT: unexpected state (20261130_301=VERSION_MISMATCH)%', 'F6b ' || pg_temp.ver();

  -- F7: 20261202_101 and 20261203_101 not applied (their rollbacks run), ledger 1 to 8: resume point.
  execute (select rb from t_f);
  __ROLLBACK10__
  perform pg_temp.ledger(v_1_8);
  assert pg_temp.st('__A9__') = 'MISSING' and pg_temp.ver() = 'RESUME_FROM __A9__', 'F7 ' || pg_temp.ver();

  -- F8: ledger claims 20261202_101 (and 20261203_101) but the effects are absent.
  perform pg_temp.ledger(c_todas);
  assert pg_temp.st('__A9__') = 'REGISTERED_NO_EFFECT' and pg_temp.st('__A10__') = 'REGISTERED_NO_EFFECT' and pg_temp.ver() like 'ABORT: unexpected state (%__A9__=REGISTERED_NO_EFFECT%', 'F8 ' || pg_temp.ver();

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
  assert pg_temp.st('20261201_301') = 'MISSING' and pg_temp.st('__A9__') = 'MISSING' and pg_temp.ver() = 'RESUME_FROM 20261201_301', 'F9 ' || pg_temp.ver();

  -- F10: non-contiguous. 20261201_301 absent but 20261202_101 applied and registered: must abort, not resume.
  execute v_def;  -- re-apply the deployed (Production-enabled) definition captured at the start
  execute v_marca;  -- and the 20261203_101 marker
  perform pg_temp.ledger(array(select v from unnest(c_todas) v where v <> '20261201_301'));
  assert pg_temp.st('20261201_301') = 'MISSING' and pg_temp.st('__A9__') = 'OK' and pg_temp.ver() like 'ABORT: unexpected state (%__A9__=OK%', 'F10 ' || pg_temp.ver();

  -- F11: 20261201_301 partially present (one function back): migrations are transactional, so abort.
  perform pg_temp.ren('rene_embalagens_hold', 'rene_embalagens');
  assert pg_temp.st('20261201_301') = 'PARTIAL' and pg_temp.ver() like 'ABORT: unexpected state (%20261201_301=PARTIAL%', 'F11 ' || pg_temp.ver();

  -- F12: the foundation's Assistente permission guard is an effect of 20261127_101: hide it. Not registered: PARTIAL.
  -- Registered: REGISTERED_NO_EFFECT. Both abort.
  perform pg_temp.ren('rene_embalagens_hold', 'rene_embalagens');
  alter function public.api_assistente_sem_permissoes() rename to api_assistente_sem_permissoes_hold;
  perform pg_temp.ledger(array[]::text[]);
  assert pg_temp.st('__A1__') = 'PARTIAL' and pg_temp.ver() like 'ABORT: unexpected state (%__A1__=PARTIAL%', 'F12 ' || pg_temp.ver();
  perform pg_temp.ledger(c_todas);
  assert pg_temp.st('__A1__') = 'REGISTERED_NO_EFFECT' and pg_temp.ver() like 'ABORT: unexpected state (%__A1__=REGISTERED_NO_EFFECT%', 'F12b ' || pg_temp.ver();
  alter function public.api_assistente_sem_permissoes_hold() rename to api_assistente_sem_permissoes;

  -- F13: the report itself is read-only: it must not have changed anything but our own rehearsal objects.
  assert (select count(*) from public.api_credenciais) = v_cred0, 'F13 credentials changed';
  raise notice 'F ok: report distinguishes ALL_APPLIED, REGISTER_ONLY, RESUME_FROM and ABORT states on a 14-digit ledger';
end $t$;
rollback;
"""


def preencher(modelo: str, extra: dict[str, str]) -> str:
    """Replace the placeholders of a rehearsal template (ledger mapping first, then section-specific text)."""
    semente = ", ".join(f"('{v}', '{n}')" for v, n in SEMENTE_LINHAS)
    texto = modelo.replace("__HELPERS__", HELPERS_LEDGER.replace("__FORMA__", FORMA).replace("__SEMENTE__", semente))
    for k, v in extra.items():
        texto = texto.replace(k, v)
    base = {
        "__DIGEST__": lv.digest_sql(),
        "__ROWS__": str(lv.BASELINE["rows"]),
        "__MAX__": lv.BASELINE["max_version"],
        "__DIG__": lv.BASELINE["digest_md5"],
        "__NSEMENTE__": str(len(SEMENTE_LINHAS)),
        "__V1__": lv.LEDGER[lv.ARQUIVOS[0]], "__N1__": lv.NOME[lv.ARQUIVOS[0]], "__A1__": lv.ARQUIVOS[0],
        "__V9__": lv.LEDGER[lv.ARQUIVOS[8]], "__N9__": lv.NOME[lv.ARQUIVOS[8]], "__A9__": lv.ARQUIVOS[8],
        "__A10__": lv.ARQUIVOS[9],
        "__ARQUIVOS_ARRAY__": ", ".join(f"'{a}'" for a in lv.ARQUIVOS),
        "__ARQUIVOS_LISTA__": ", ".join(lv.ARQUIVOS),
    }
    for k, v in base.items():
        texto = texto.replace(k, v)
    sobras = [k for k in list(base) + list(extra) + ["__HELPERS__", "__FORMA__", "__SEMENTE__"] if k in texto]
    if sobras:
        raise SystemExit(f"unreplaced placeholder(s) in a rehearsal template: {sobras}")
    return texto


def chunk_do_runner(arquivo_prefixo: str) -> str:
    runner = ler("scripts/rene-api/prod/rene_api_prod_migrations.sql")
    m = re.search(rf"-- ===== BEGIN {arquivo_prefixo}_[^\n]*=====\n(.*?)-- ===== END ", runner, re.S)
    if not m:
        raise SystemExit(f"runner chunk {arquivo_prefixo} not found")
    return sem_begin_commit(m.group(1))


def secao_c() -> str:
    runner = ler("scripts/rene-api/prod/rene_api_prod_migrations.sql")
    reg = re.search(r"-- ledger entry:[^\n]*\n(do \$registro\$.*?\$registro\$;\ninsert into supabase_migrations\.schema_migrations[^\n]*\nvalues \('" + lv.LEDGER[lv.ARQUIVOS[0]] + r"'[^\n]*;\n)", runner, re.S)
    if not reg:
        raise SystemExit("registration statements of the first migration not found in the runner")
    return preencher(SECAO_C, {"__GUARDA__": literal("guarda", bloco_do(runner)), "__INS__": literal("insert", reg.group(1))})


def marcador_20261203_101() -> str:
    """The marker comment of 20261203_101 (its only probe-able effect), copied from the migration. On QA the
    migration's coverage loop is a no-op (every guard exists), so only the marker needs to be applied here."""
    m = re.search(r"comment on function public\.api_bloquear_identidade_maquina\(\)\n\s+is '[^']*';\n", ler("supabase/migrations/20261203_101_reconcile_machine_identity_guard_coverage.sql"))
    if not m:
        raise SystemExit("marker comment not found in 20261203_101")
    return m.group(0)


def secoes_ef() -> str:
    chunk = chunk_do_runner("20261202_101")
    relatorio = ler("scripts/rene-api/prod/prod_05_recovery_report.sql")
    rollback = sem_begin_commit(ler("supabase/rollback/20261202_101_enable_rene_prod_provisioning_ROLLBACK.sql"))
    nomes = ", ".join(f"('{a}', '{lv.LEDGER[a]}', '{lv.NOME[a]}')" for a in lv.ARQUIVOS)
    return preencher(SECOES_EF, {"__CHUNK__": literal("chunk", chunk), "__ROLLBACK__": literal("rollback_f", rollback),
                                 "__REPORT__": literal("relatorio", relatorio), "__NOMES__": nomes,
                                 "__RECONCILE__": reconciliacao.bloco() + marcador_20261203_101(),
                                 "__ROLLBACK10__": sem_begin_commit(ler("supabase/rollback/20261203_101_reconcile_machine_identity_guard_coverage_ROLLBACK.sql"))})


def construir() -> str:
    ef = secoes_ef()
    ativar = bloco_do(ler("scripts/rene-api/prod/prod_03_ativar.sql"))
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

{secao_c()}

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
