-- Safe before/after audit: catalog + scheduler configuration only.
-- No application/review/participant/admin rows or Storage objects are read.
-- No security-definer application function is executed.
select jsonb_build_object(
 'connection', jsonb_build_object('database',current_database(),'role',current_user,
   'server_version',current_setting('server_version')),
 'columns', (select jsonb_agg(t order by t.table_schema,t.table_name,t.ordinal_position) from (
  select table_schema,table_name,column_name,ordinal_position,udt_name,is_nullable,column_default
  from information_schema.columns where
   (table_schema='public' and table_name in ('application_submissions','review_submissions',
    'event_participants','dates','admin_users','site_settings'))
   or (table_schema='storage' and table_name='objects')
 ) t),
 'storage_rls', (select jsonb_build_object('enabled',c.relrowsecurity,
   'forced',c.relforcerowsecurity,'owner',pg_get_userbyid(c.relowner))
  from pg_class c where c.oid='storage.objects'::regclass),
 'relations', (select jsonb_agg(t order by t.name) from (
  select c.relname name, c.relkind, pg_get_userbyid(c.relowner) owner,
   c.relrowsecurity, c.relforcerowsecurity, c.reloptions, c.relacl::text,
   case when c.relkind='v' then pg_get_viewdef(c.oid,true) end definition
  from pg_class c join pg_namespace n on n.oid=c.relnamespace
  where n.nspname='public' and c.relname in (
   'application_submissions','review_submissions','event_participants','dates',
   'admin_users','site_settings','event_participant_public','review_event_dates')
 ) t),
 'policies', (select jsonb_agg(t order by t.schemaname,t.tablename,t.policyname) from (
  select schemaname,tablename,policyname,permissive,roles,cmd,qual,with_check
  from pg_policies where schemaname='public' or (schemaname='storage' and tablename='objects')
 ) t),
 'functions', (select jsonb_agg(t order by t.signature) from (
  select p.oid::regprocedure::text signature,pg_get_userbyid(p.proowner) owner,
   p.prosecdef,p.proconfig,p.proacl::text,pg_get_function_result(p.oid) result_type,
   pg_get_functiondef(p.oid) definition
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and p.proname in ('delete_expired_rejected_submissions',
   'is_application_admin','rls_auto_enable','get_review_participants')
 ) t),
 'column_acl', (select jsonb_agg(t order by t.relname,t.attname) from (
  select c.relname,a.attname,a.attacl::text from pg_attribute a
  join pg_class c on c.oid=a.attrelid join pg_namespace n on n.oid=c.relnamespace
  where n.nspname='public' and a.attnum>0 and not a.attisdropped and a.attacl is not null
 ) t),
 'role_memberships', (select jsonb_agg(t) from (
  select r.rolname granted_role,m.rolname member,am.inherit_option,am.set_option
  from pg_auth_members am join pg_roles r on r.oid=am.roleid join pg_roles m on m.oid=am.member
  where m.rolname in ('anon','authenticated','service_role','authenticator')
 ) t),
 'role_flags', (select jsonb_agg(t) from (
  select rolname,rolsuper,rolbypassrls,rolcanlogin from pg_roles
  where rolname in ('anon','authenticated','service_role','postgres')
 ) t),
 'constraints', (select jsonb_agg(t order by t.relname,t.conname) from (
  select c.relname,con.conname,pg_get_constraintdef(con.oid,true) definition
  from pg_constraint con join pg_class c on c.oid=con.conrelid
  where con.conrelid in ('public.application_submissions'::regclass,
    'public.event_participants'::regclass,'public.review_submissions'::regclass,'public.dates'::regclass)
 ) t),
 'public_default_acl', (select jsonb_agg(t) from (
  select pg_get_userbyid(defaclrole) owner,defaclobjtype,defaclacl::text
  from pg_default_acl where defaclnamespace='public'::regnamespace
 ) t),
 'event_triggers', (select jsonb_agg(t) from (
  select evtname,evtenabled,evtfoid::regprocedure::text,evttags,pg_get_userbyid(evtowner) owner
  from pg_event_trigger where evtname='ensure_rls'
 ) t)
) as metadata;

-- cron.job is installed on the audited production baseline.
select jobid,schedule,username,active,
 command='select public.delete_expired_rejected_submissions();' as expected_command
from cron.job where command like '%delete_expired_rejected_submissions%';

-- Effective privileges include PUBLIC and role inheritance.
select r.rolname,c.relname,
 array(select p from unnest(array['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','TRIGGER','REFERENCES','MAINTAIN']) p
       where has_table_privilege(r.oid,c.oid,p)) as table_privileges,
 array(select a.attname from pg_attribute a where a.attrelid=c.oid and a.attnum>0 and not a.attisdropped
       and has_column_privilege(r.oid,c.oid,a.attnum,'INSERT') order by a.attnum) as insert_columns,
 array(select a.attname from pg_attribute a where a.attrelid=c.oid and a.attnum>0 and not a.attisdropped
       and has_column_privilege(r.oid,c.oid,a.attnum,'UPDATE') order by a.attnum) as update_columns
from pg_roles r cross join pg_class c join pg_namespace n on n.oid=c.relnamespace
where r.rolname in ('anon','authenticated','service_role') and n.nspname='public'
 and c.relkind in ('r','v') order by r.rolname,c.relname;

select r.rolname,p.oid::regprocedure::text signature,
 has_function_privilege(r.oid,p.oid,'EXECUTE') can_execute
from pg_roles r cross join pg_proc p join pg_namespace n on n.oid=p.pronamespace
where r.rolname in ('anon','authenticated','service_role') and n.nspname='public'
 and p.proname in ('delete_expired_rejected_submissions','is_application_admin','rls_auto_enable','get_review_participants')
order by r.rolname,signature;
