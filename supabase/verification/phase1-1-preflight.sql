-- Read-only deployment check. No private rows, RPC calls, writes or DDL.
-- Reads catalogs, the application_open flag and cron scheduler configuration.
-- Derived from the pending migration; never includes compatibility-counts.sql.
\set ON_ERROR_STOP on
begin read only;
set local lock_timeout = '5s';
set local statement_timeout = '30s';
set local search_path = pg_catalog, public;

do $guard$
declare
  table_name text;
  actual_policies jsonb;
begin
  foreach table_name in array array[
    'application_submissions', 'review_submissions', 'event_participants',
    'dates', 'admin_users', 'site_settings'
  ] loop
    if not exists (
      select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace
      where n.nspname = 'public' and c.relname = table_name
        and c.relkind = 'r' and c.relrowsecurity
        and pg_get_userbyid(c.relowner) = 'postgres'
    ) then
      raise exception 'Missing table/RLS or unexpected owner: %', table_name;
    end if;
  end loop;
  -- Read-only flag check. The migration itself repeats it with a row lock.
  perform 1 from public.site_settings
    where key = 'application_open' and enabled = false;
  if not found then
    raise exception 'Applications must remain closed';
  end if;
  if not (select relrowsecurity from pg_class where oid='storage.objects'::regclass) then
    raise exception 'storage.objects RLS must be enabled';
  end if;
  if current_user <> 'postgres' or exists (
    select 1 from pg_roles where rolname in ('anon','authenticated') and (rolsuper or rolbypassrls)
  ) or exists (
    select 1 from pg_auth_members where member in ('anon'::regrole,'authenticated'::regrole)
  ) then
    raise exception 'Unexpected apply role or web role elevation/membership';
  end if;
  if exists (
    select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and p.proname in
      ('is_application_admin','delete_expired_rejected_submissions','rls_auto_enable','get_review_participants')
      and (pg_get_userbyid(p.proowner)<>'postgres' or
        not ((p.proname='get_review_participants' and p.proargtypes='2950'::oidvector)
          or (p.proname<>'get_review_participants' and p.pronargs=0)))
  ) or not exists (
    select 1 from pg_event_trigger where evtname='ensure_rls' and evtenabled='O'
      and evtfoid='public.rls_auto_enable()'::regprocedure and pg_get_userbyid(evtowner)='postgres'
  ) then
    raise exception 'Unexpected function owner/overload or missing RLS event trigger';
  end if;
  if not has_table_privilege('service_role','public.application_submissions','DELETE')
    or not (select rolbypassrls from pg_roles where rolname='service_role') then
    raise exception 'Maintenance role contract changed';
  end if;
  if exists (
    select 1 from (values
      ('event_participant_public',$view$SELECTparticipant.id,participant.date_id,participant.submission_id,participant.participant_number,participant.nickname,submission.name,submission.kakao_id,submission.genderFROMevent_participantsparticipantJOINapplication_submissionssubmissionONsubmission.id=participant.submission_idWHEREsubmission.selection_status='selected'::text;$view$),
      ('review_event_dates',$view$SELECTid,event_date,title,program_type,display_orderFROMdatesWHEREis_active=trueORDERBYdisplay_order,created_at;$view$)
    ) expected(name,definition)
    left join pg_class c on c.oid=to_regclass('public.'||expected.name)
    where c.oid is null or c.relkind<>'v' or pg_get_userbyid(c.relowner)<>'postgres'
      or regexp_replace(pg_get_viewdef(c.oid,true),'[[:space:]]+','','g')<>expected.definition
  ) then
    raise exception 'Unexpected private/public View definition or owner';
  end if;
  -- Exact policy manifest follows: roles, commands, permissiveness, USING and
  -- WITH CHECK are compared, including any unexpected additional policies.
  -- Only whitespace in deparsed expressions is ignored. Public active-date
  -- roles accept the known before/after states, allowing safe reapplication.
  select jsonb_agg(jsonb_build_array(schemaname,tablename,policyname,permissive,
    case when schemaname='public' and tablename='dates'
      and policyname='Allow public active date reads'
      and roles in (array['anon']::name[], array['anon','authenticated']::name[])
      then array['anon','authenticated']::name[] else roles end,
    cmd,regexp_replace(qual,'[[:space:]]+','','g'),
    regexp_replace(with_check,'[[:space:]]+','','g'))
    order by schemaname collate "C",tablename collate "C",policyname collate "C")
    into actual_policies
  from pg_policies where
    (schemaname='public' and tablename in ('application_submissions','review_submissions',
      'event_participants','dates','admin_users','site_settings'))
    or (schemaname='storage' and tablename='objects');
  if actual_policies is distinct from $policies$
[
  ["public","admin_users","Allow admins to read admin users","PERMISSIVE",["authenticated"],"SELECT","is_application_admin()",null],
  ["public","application_submissions","Allow admins to read submissions","PERMISSIVE",["authenticated"],"SELECT","is_application_admin()",null],
  ["public","application_submissions","Allow admins to update submissions","PERMISSIVE",["authenticated"],"UPDATE","is_application_admin()","is_application_admin()"],
  ["public","application_submissions","Allow authenticated application inserts","PERMISSIVE",["authenticated"],"INSERT",null,"true"],
  ["public","application_submissions","Allow public application inserts","PERMISSIVE",["anon"],"INSERT",null,"COALESCE((SELECTsite_settings.enabledFROMsite_settingsWHERE(site_settings.key='application_open'::text)),false)"],
  ["public","application_submissions","Require open applications for anonymous inserts","RESTRICTIVE",["anon"],"INSERT",null,"COALESCE((SELECTsite_settings.enabledFROMsite_settingsWHERE(site_settings.key='application_open'::text)),false)"],
  ["public","application_submissions","Require open applications for authenticated inserts","RESTRICTIVE",["authenticated"],"INSERT",null,"COALESCE((SELECTsite_settings.enabledFROMsite_settingsWHERE(site_settings.key='application_open'::text)),false)"],
  ["public","dates","Allow admins to manage dates","PERMISSIVE",["authenticated"],"ALL","is_application_admin()","is_application_admin()"],
  ["public","dates","Allow public active date reads","PERMISSIVE",["anon","authenticated"],"SELECT","(is_active=true)",null],
  ["public","event_participants","Allow admins to manage event participants","PERMISSIVE",["authenticated"],"ALL","is_application_admin()","is_application_admin()"],
  ["public","review_submissions","Allow admins to read review submissions","PERMISSIVE",["authenticated"],"SELECT","is_application_admin()",null],
  ["public","review_submissions","Allow public review inserts","PERMISSIVE",["anon","authenticated"],"INSERT",null,"true"],
  ["public","site_settings","Allow public application setting reads","PERMISSIVE",["anon","authenticated"],"SELECT","(key='application_open'::text)",null],
  ["storage","objects","Allow admins to read application files","PERMISSIVE",["authenticated"],"SELECT","((bucket_id='application-files'::text)ANDis_application_admin())",null],
  ["storage","objects","Allow admins to update application files","PERMISSIVE",["authenticated"],"UPDATE","((bucket_id='application-files'::text)ANDis_application_admin())","((bucket_id='application-files'::text)ANDis_application_admin())"],
  ["storage","objects","Allow admins to upload application files","PERMISSIVE",["authenticated"],"INSERT",null,"((bucket_id='application-files'::text)ANDis_application_admin())"],
  ["storage","objects","Allow authenticated application file uploads","PERMISSIVE",["authenticated"],"INSERT",null,"(bucket_id='application-files'::text)"],
  ["storage","objects","Allow public application file uploads","PERMISSIVE",["anon"],"INSERT",null,"((bucket_id='application-files'::text)ANDCOALESCE((SELECTsite_settings.enabledFROMsite_settingsWHERE(site_settings.key='application_open'::text)),false))"],
  ["storage","objects","Require open applications for anonymous file uploads","RESTRICTIVE",["anon"],"INSERT",null,"((bucket_id<>'application-files'::text)ORCOALESCE((SELECTsite_settings.enabledFROMsite_settingsWHERE(site_settings.key='application_open'::text)),false))"],
  ["storage","objects","Require open applications for authenticated file uploads","RESTRICTIVE",["authenticated"],"INSERT",null,"((bucket_id<>'application-files'::text)OR(SELECTis_application_admin()ASis_application_admin)ORCOALESCE((SELECTsite_settings.enabledFROMsite_settingsWHERE(site_settings.key='application_open'::text)),false))"]
]
$policies$::jsonb then
    raise exception 'RLS policy definition/role drift: stop and review metadata';
  end if;
  -- Metadata only. Never execute the cleanup function as a migration check.
  if to_regclass('cron.job') is null or (
    select count(*) from cron.job
    where command like '%delete_expired_rejected_submissions%'
  ) <> 1 or not exists (
    select 1 from cron.job where active and username='postgres'
      and schedule='20 3 * * *' and command='select public.delete_expired_rejected_submissions();'
  ) then
    raise exception 'Expected unchanged postgres cleanup schedule';
  end if;
end
$guard$;

\ir phase1-1-metadata.sql
commit;
\echo 'Phase 1-1 read-only preflight passed. Repeat guards during migration.'
