-- Phase 1-1. Review in an isolated PostgreSQL 17 environment before approval.
-- Production has no migration history: DO NOT replay older migrations.
-- No existing rows, columns, constraints, Storage policies or cron jobs change.
begin;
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
  -- Hold the closed setting against concurrent changes until this transaction
  -- ends. This locks the config row; it does not update any existing data.
  perform 1 from public.site_settings
    where key = 'application_open' and enabled = false for share;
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

-- Preserve this function's OID and every dependent policy. Definer is necessary
-- for the admin_users lookup: its SELECT policy itself calls this function.
create or replace function public.is_application_admin()
returns boolean
language sql stable security definer
set search_path = pg_catalog
as $function$
  select auth.uid() is not null and exists (
    select 1 from public.admin_users
    where email = auth.email() and is_active = true
  );
$function$;
revoke all on function public.is_application_admin() from public, anon;
grant execute on function public.is_application_admin() to authenticated, service_role;

-- Cron runs as postgres. service_role retains its existing base DELETE/RLS
-- bypass privileges. Invoker removes unnecessary privilege escalation entirely.
alter function public.delete_expired_rejected_submissions() security invoker;
alter function public.delete_expired_rejected_submissions() set search_path = pg_catalog;
revoke all on function public.delete_expired_rejected_submissions()
  from public, anon, authenticated;
grant execute on function public.delete_expired_rejected_submissions() to service_role;

-- Keep owner, body and ensure_rls event trigger. This is not a web RPC.
revoke all on function public.rls_auto_enable()
  from public, anon, authenticated, service_role;

-- Keep legacy columns for administrative consumers; base RLS now applies.
alter view public.event_participant_public set (security_invoker = true);
alter view public.review_event_dates set (security_invoker = true);

-- Active dates are public metadata for both signed-out and signed-in visitors.
-- No application_submissions or event_participants RLS is broadened.
alter policy "Allow public active date reads" on public.dates
  to anon, authenticated;

-- Explicit public projection. Definer is the narrow exception needed to avoid
-- granting public access to either private base table. No dynamic SQL, no PII
-- snapshots, no nickname (which may contain a real name), no submission ID.
-- Participant UUID is retained solely for existing review FK compatibility.
create or replace function public.get_review_participants(p_date_id uuid)
returns table (id uuid, participant_number text, gender text)
language sql stable security definer
set search_path = pg_catalog
as $function$
  select participant.id, participant.participant_number,
    case when submission.gender in ('남성', '여성', '기타 / 응답하지 않음')
      then submission.gender else null end as gender
  from public.event_participants participant
  join public.application_submissions submission
    on submission.id = participant.submission_id
    and submission.date_id = participant.date_id
  join public.dates event_date on event_date.id = participant.date_id
  where participant.date_id = p_date_id
    and event_date.is_active = true
    and submission.selection_status = 'selected'
    -- participant_number is free text in existing data: never expose arbitrary
    -- names, phone numbers, handles, whitespace padding or long numeric strings.
    -- Keep the current documented event-number format, without rewriting rows.
    and participant.participant_number ~ '^(남자|여자) [1-9][0-9]{0,2}번$'
  order by participant.participant_number;
$function$;
revoke all on function public.get_review_participants(uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.get_review_participants(uuid)
  to anon, authenticated, service_role;
comment on function public.get_review_participants(uuid) is
  'Intentional public projection: active event participant UUID/number/gender only. Not proof of participant identity; Phase 1-2 must authenticate review submissions.';

-- Table REVOKE alone does not remove old column grants. Clear both layers.
do $grants$
declare
  object_name text;
  column_list text;
begin
  foreach object_name in array array[
    'application_submissions', 'review_submissions', 'event_participants',
    'dates', 'admin_users', 'site_settings',
    'event_participant_public', 'review_event_dates'
  ] loop
    execute format('revoke all privileges on table public.%I from public, anon, authenticated', object_name);
    select string_agg(format('%I', a.attname), ', ' order by a.attnum)
      into column_list
    from pg_attribute a
    where a.attrelid = format('public.%I', object_name)::regclass
      and a.attnum > 0 and not a.attisdropped;
    execute format('revoke all privileges (%s) on table public.%I from public, anon, authenticated',
      column_list, object_name);
  end loop;
end
$grants$;

grant select on public.dates, public.site_settings, public.review_event_dates
  to anon, authenticated;
grant select on public.application_submissions, public.review_submissions,
  public.event_participants, public.admin_users, public.event_participant_public
  to authenticated;
grant insert, update on public.dates, public.event_participants to authenticated;

-- authenticated is shared by regular users and admins: grants are only the SQL
-- ceiling; the unchanged admin USING + WITH CHECK policies authorize each row.
grant update (
  payment_status, selection_status, matching_status, match_group, matched_with,
  admin_note, score, reviewed_at, date_id, preferred_date, rejected_at, selected_at,
  ai_character_photos
) on public.application_submissions to authenticated;

-- Public INSERT excludes IDs/timestamps and all administrative state. Defaults
-- remain unpaid/pending/NULL; the admin UI displays NULL 1:1 status as unmatched.
-- application_open=false and existing restrictive policies still deny INSERT.
grant insert (
  payload, date_id, name, phone, applicant_name, applicant_phone, kakao_id, gender,
  birth_year, region, school, major, residence, job, height, weight, smoking,
  program_type, preferred_date, companion_name, preferred_age, avoided_age,
  avoided_person, ideal_type, self_intro, drink, drink_temperature,
  privacy_confirmed, student_status_confirmed, after_meeting_confirmed,
  refund_confirmed, kakao_required_confirmed, employment_files, profile_photos
) on public.application_submissions to anon, authenticated;

-- Preserve the current anonymous review flow until Phase 1-2. Self-reported
-- name/contact and participant/choice IDs are NOT verified. Private snapshots,
-- submission IDs and created_at/id cannot be supplied through the table API.
grant insert (
  payload, date_id, event_date, reviewer_participant_id, reviewer_name,
  invite_kakao_id, participant_gender, participant_number, overall_satisfaction,
  traffic_source, has_after_interest, first_choice, first_choice_participant_id,
  second_choice, second_choice_participant_id, third_choice,
  third_choice_participant_id, choice_reason, good_points, improvement_points,
  next_participation, operation_consent, contact_share_consent,
  one_way_private_confirmed
) on public.review_submissions to anon, authenticated;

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

notify pgrst, 'reload schema';
commit;
