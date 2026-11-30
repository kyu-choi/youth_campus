-- DEV read-only verification, after approved bootstrap and before Phase 1-1.
\set ON_ERROR_STOP on
\ir assert-dev.sql
\ir ../verification/phase1-1-preflight.sql
begin read only;
do $verify_dev_baseline$
begin
 if (select count(*) from information_schema.columns where table_schema='public'
   and table_name in ('application_submissions','review_submissions','event_participants','dates','admin_users','site_settings'))<>110
   or (select count(*) from pg_constraint c join pg_namespace n on n.oid=c.connamespace where n.nspname='public')<>18
   or (select count(*) from pg_indexes where schemaname='public')<>26 then
  raise exception 'DEV baseline column/constraint/index counts differ from reviewed metadata';
 end if;
 if has_any_column_privilege('anon','public.event_participant_public','SELECT')
   or has_function_privilege('anon','public.delete_expired_rejected_submissions()','EXECUTE')
   or has_function_privilege('authenticated','public.delete_expired_rejected_submissions()','EXECUTE') then
  raise exception 'Unsafe public View/cleanup ACL in DEV baseline';
 end if;
end;
$verify_dev_baseline$;
commit;
