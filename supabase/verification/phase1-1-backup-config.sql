-- PREPARATION ONLY. Run after separate approval of the external backup path/scope.
-- Verified source project: zvyjsibehrbpcmeztkln. SQL cannot authenticate a network
-- project ref: verify MCP identity AND the TLS connection host/tenant beforehand.
-- Use native psql -X -q -A -t --output=<approved external PRIVATE path>.
-- Do not run through a tool that prints query results into chat. Cron commands
-- and function definitions may contain confidential configuration.
-- No customer rows, auth users, object contents, role passwords or root keys
-- are queried here. This config manifest is NOT a database/data backup.
\set ON_ERROR_STOP on
begin read only;
set local statement_timeout='15s';
set local lock_timeout='5s';
set local search_path=pg_catalog,public;

do $source_guard$
begin
 if current_user<>'postgres' or current_database()<>'postgres'
   or current_setting('server_version_num')::integer/10000<>17
   or to_regnamespace('youth_campus_dev') is not null then
  raise exception 'Unexpected source; stop and verify Production connection';
 end if;
 if to_regclass('public.application_submissions') is null
   or to_regclass('public.review_submissions') is null
   or to_regclass('cron.job') is null then
  raise exception 'Expected application/cron baseline is missing';
 end if;
 if not exists(select 1 from public.site_settings
   where key='application_open' and enabled=false) then
  raise exception 'Applications must remain closed';
 end if;
end;
$source_guard$;

select jsonb_build_object(
 'expected_project_ref','zvyjsibehrbpcmeztkln',
 'connection',jsonb_build_object('database',current_database(),'role',current_user,
   'server_version',current_setting('server_version')),
 'database_acl',(select datacl::text from pg_database where datname=current_database()),
 'extensions',(select jsonb_agg(t order by t.name) from (
   select e.extname name,e.extversion version,n.nspname schema,
     pg_get_userbyid(e.extowner) owner,
     (select jsonb_agg(x::regclass::text) from unnest(e.extconfig) x) config_relations
   from pg_extension e join pg_namespace n on n.oid=e.extnamespace
 ) t),
 'role_flags',(select jsonb_agg(t order by t.rolname) from (
   select rolname,rolsuper,rolinherit,rolcreaterole,rolcreatedb,rolcanlogin,
     rolreplication,rolbypassrls,rolconnlimit,rolvaliduntil from pg_roles
 ) t),
 'role_memberships',(select jsonb_agg(t order by t.member,t.role) from (
   select pg_get_userbyid(member) member,pg_get_userbyid(roleid) role,
     pg_get_userbyid(grantor) grantor,admin_option,inherit_option,set_option
   from pg_auth_members
 ) t),
 'event_triggers',(select jsonb_agg(t order by t.evtname) from (
   select evtname,evtevent,evtenabled,evttags,pg_get_userbyid(evtowner) owner,
     evtfoid::regprocedure::text function,pg_get_functiondef(evtfoid) function_definition
   from pg_event_trigger
 ) t),
 'storage_bucket',(select jsonb_agg(t) from (
   select id,name,public,file_size_limit,allowed_mime_types
   from storage.buckets where id='application-files'
 ) t),
 'storage_policies',(select jsonb_agg(t order by t.tablename,t.policyname) from (
   select tablename,policyname,permissive,roles,cmd,qual,with_check
   from pg_policies where schemaname='storage' and tablename in ('objects','buckets')
 ) t),
 'storage_relations',(select jsonb_agg(t order by t.name) from (
   select relname name,pg_get_userbyid(relowner) owner,relrowsecurity,
     relforcerowsecurity,relacl::text acl from pg_class
   where relnamespace='storage'::regnamespace and relname in ('objects','buckets')
 ) t),
 'cron_jobs',(select jsonb_agg(to_jsonb(j) order by j.jobid) from cron.job j),
 'cron_settings',jsonb_build_object('timezone',current_setting('cron.timezone',true),
   'database_name',current_setting('cron.database_name',true),
   'launch_active_jobs',current_setting('cron.launch_active_jobs',true)),
 'shared_preload_libraries',current_setting('shared_preload_libraries',true)
) as backup_configuration;
commit;
