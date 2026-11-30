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

do $verify$
declare
  web_role text;
  object_name text;
  column_name text;
  expected_read boolean;
  expected_write boolean;
  expected_insert boolean;
  expected_update boolean;
  application_insert_columns constant text[] := array[
    'payload','date_id','name','phone','applicant_name','applicant_phone','kakao_id','gender',
    'birth_year','region','school','major','residence','job','height','weight','smoking',
    'program_type','preferred_date','companion_name','preferred_age','avoided_age',
    'avoided_person','ideal_type','self_intro','drink','drink_temperature',
    'privacy_confirmed','student_status_confirmed','after_meeting_confirmed',
    'refund_confirmed','kakao_required_confirmed','employment_files','profile_photos'];
  application_update_columns constant text[] := array[
    'payment_status','selection_status','matching_status','match_group','matched_with',
    'admin_note','score','reviewed_at','date_id','preferred_date','rejected_at','selected_at','ai_character_photos'];
  review_insert_columns constant text[] := array[
    'payload','date_id','event_date','reviewer_participant_id','reviewer_name',
    'invite_kakao_id','participant_gender','participant_number','overall_satisfaction',
    'traffic_source','has_after_interest','first_choice','first_choice_participant_id',
    'second_choice','second_choice_participant_id','third_choice','third_choice_participant_id',
    'choice_reason','good_points','improvement_points','next_participation',
    'operation_consent','contact_share_consent','one_way_private_confirmed'];
begin
  foreach web_role in array array['anon', 'authenticated'] loop
    foreach object_name in array array[
      'application_submissions', 'review_submissions', 'event_participants',
      'dates', 'admin_users', 'site_settings',
      'event_participant_public', 'review_event_dates'
    ] loop
      expected_read := web_role='authenticated'
        or object_name in ('dates','site_settings','review_event_dates');
      expected_write := web_role='authenticated' and object_name in ('dates','event_participants');
      if has_table_privilege(web_role,'public.'||object_name,'SELECT') <> expected_read
        or has_table_privilege(web_role,'public.'||object_name,'INSERT') <> expected_write
        or has_table_privilege(web_role,'public.'||object_name,'UPDATE') <> expected_write then
        raise exception 'Unexpected effective SELECT/INSERT/UPDATE ceiling: % %',web_role,object_name;
      end if;
      for column_name in select a.attname from pg_attribute a
        where a.attrelid=format('public.%I',object_name)::regclass
          and a.attnum>0 and not a.attisdropped
      loop
        expected_insert := expected_write
          or (object_name='application_submissions' and column_name=any(application_insert_columns))
          or (object_name='review_submissions' and column_name=any(review_insert_columns));
        expected_update := expected_write or (web_role='authenticated'
          and object_name='application_submissions' and column_name=any(application_update_columns));
        if has_column_privilege(web_role,'public.'||object_name,column_name,'SELECT') <> expected_read
          or has_column_privilege(web_role,'public.'||object_name,column_name,'INSERT') <> expected_insert
          or has_column_privilege(web_role,'public.'||object_name,column_name,'UPDATE') <> expected_update then
          raise exception 'Unexpected effective column privilege: % %.%',web_role,object_name,column_name;
        end if;
      end loop;
      if has_table_privilege(web_role, 'public.' || object_name, 'TRUNCATE')
        or has_table_privilege(web_role, 'public.' || object_name, 'TRIGGER')
        or has_any_column_privilege(web_role, 'public.' || object_name, 'REFERENCES')
        or has_table_privilege(web_role, 'public.' || object_name, 'DELETE')
        or has_table_privilege(web_role, 'public.' || object_name, 'MAINTAIN') then
        raise exception 'Unexpected inherited/table/column privilege: % %', web_role, object_name;
      end if;
    end loop;
    if has_function_privilege(web_role, 'public.delete_expired_rejected_submissions()', 'EXECUTE')
      or has_function_privilege(web_role, 'public.rls_auto_enable()', 'EXECUTE')
      or has_column_privilege(web_role, 'public.application_submissions', 'payment_status', 'INSERT')
      or has_column_privilege(web_role, 'public.application_submissions', 'selection_status', 'INSERT')
      or has_column_privilege(web_role, 'public.application_submissions', 'matching_status', 'INSERT')
      or has_column_privilege(web_role, 'public.application_submissions', 'admin_note', 'INSERT') then
      raise exception 'Unexpected effective function or administrative INSERT privilege: %', web_role;
    end if;
  end loop;
  if exists (
    select 1 from pg_proc p cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) acl
    where p.oid in ('public.is_application_admin()'::regprocedure,
      'public.delete_expired_rejected_submissions()'::regprocedure,
      'public.rls_auto_enable()'::regprocedure,'public.get_review_participants(uuid)'::regprocedure)
      and acl.grantee=0
  ) or has_function_privilege('anon','public.is_application_admin()','EXECUTE')
    or not has_function_privilege('authenticated','public.is_application_admin()','EXECUTE')
    or not has_function_privilege('service_role','public.delete_expired_rejected_submissions()','EXECUTE')
    or has_function_privilege('service_role','public.rls_auto_enable()','EXECUTE')
    or not has_function_privilege('anon','public.get_review_participants(uuid)','EXECUTE')
    or not has_function_privilege('authenticated','public.get_review_participants(uuid)','EXECUTE') then
    raise exception 'PUBLIC or intended effective function privileges differ';
  end if;
  if exists (
    select 1 from pg_class c where c.oid in
      ('public.event_participant_public'::regclass,'public.review_event_dates'::regclass)
      and not coalesce(c.reloptions @> array['security_invoker=true'],false)
  ) or exists (
    select 1 from pg_proc p where p.oid in
      ('public.is_application_admin()'::regprocedure,'public.get_review_participants(uuid)'::regprocedure)
      and (not p.prosecdef or not coalesce(p.proconfig @> array['search_path=pg_catalog'],false)
        or pg_get_userbyid(p.proowner)<>'postgres')
  ) or (select prosecdef from pg_proc where oid='public.delete_expired_rejected_submissions()'::regprocedure)
    or (select pg_get_function_result('public.get_review_participants(uuid)'::regprocedure))
      <> 'TABLE(id uuid, participant_number text, gender text)' then
    raise exception 'Unexpected view/function security mode or public return fields';
  end if;
end
$verify$;

\ir phase1-1-metadata.sql
commit;
\echo 'Phase 1-1 read-only postflight passed.'
