-- TEST ONLY: synthetic, schema-only reproduction of 2026-11-30 metadata.
-- Never replay historical migrations. Auth/Storage/cron here are minimal stubs.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() <> 'cheongchun_phase11_test' THEN
    RAISE EXCEPTION 'Only run in a disposable cheongchun_phase11_test database';
  END IF;
END $$;
do $$ begin
 if not exists(select 1 from pg_roles where rolname='anon') then create role anon nologin; end if;
 if not exists(select 1 from pg_roles where rolname='authenticated') then create role authenticated nologin; end if;
 if not exists(select 1 from pg_roles where rolname='service_role') then create role service_role nologin bypassrls; end if;
end $$;
create schema auth;
create schema storage;
create schema cron;
grant usage on schema public, auth, storage to anon, authenticated, service_role;
create function auth.uid() returns uuid language sql stable as $$
 select nullif(current_setting('request.jwt.claims', true)::jsonb ->> 'sub', '')::uuid;
$$;
create function auth.email() returns text language sql stable as $$
 select current_setting('request.jwt.claims', true)::jsonb ->> 'email';
$$;
create table public.admin_users (
  "email" text not null,
  "name" text,
  "is_active" boolean default true not null,
  "created_at" timestamp with time zone default now() not null
);
alter table public.admin_users add primary key (email);
alter table public.admin_users enable row level security;
create table public.dates (
  "id" uuid default gen_random_uuid() not null,
  "title" text not null,
  "event_date" text not null,
  "program_type" text default '다대다 로테이션 소개팅'::text not null,
  "location" text,
  "max_male" integer,
  "max_female" integer,
  "is_active" boolean default true not null,
  "display_order" integer default 0 not null,
  "created_at" timestamp with time zone default now() not null
);
alter table public.dates add primary key (id);
alter table public.dates enable row level security;
create table public.application_submissions (
  "id" uuid default gen_random_uuid() not null,
  "applicant_name" text,
  "applicant_phone" text,
  "preferred_date" text,
  "payload" jsonb not null,
  "created_at" timestamp with time zone default now() not null,
  "kakao_id" text,
  "gender" text,
  "birth_year" integer,
  "region" text,
  "school" text,
  "program_type" text,
  "match_group" text,
  "matched_with" uuid,
  "admin_note" text,
  "score" integer,
  "reviewed_at" timestamp with time zone,
  "name" text,
  "phone" text,
  "privacy_confirmed" boolean,
  "companion_name" text,
  "major" text,
  "residence" text,
  "job" text,
  "height" integer,
  "weight" integer,
  "smoking" text,
  "preferred_age" text,
  "avoided_age" text,
  "avoided_person" text,
  "ideal_type" text,
  "self_intro" text,
  "drink" text,
  "drink_temperature" text,
  "employment_files" jsonb default '[]'::jsonb not null,
  "profile_photos" jsonb default '[]'::jsonb not null,
  "student_status_confirmed" boolean,
  "after_meeting_confirmed" boolean,
  "refund_confirmed" boolean,
  "kakao_required_confirmed" boolean,
  "payment_status" text default 'unpaid'::text not null,
  "matching_status" text,
  "ai_character_photos" jsonb default '[]'::jsonb not null,
  "date_id" uuid,
  "selection_status" text default 'pending'::text not null,
  "rejected_at" timestamp with time zone,
  "selected_at" timestamp with time zone
);
alter table public.application_submissions add primary key (id);
alter table public.application_submissions enable row level security;
create table public.event_participants (
  "id" uuid default gen_random_uuid() not null,
  "date_id" uuid not null,
  "submission_id" uuid not null,
  "participant_number" text,
  "nickname" text,
  "attendance_status" text default 'pending'::text not null,
  "checked_in_at" timestamp with time zone,
  "created_at" timestamp with time zone default now() not null,
  "updated_at" timestamp with time zone default now() not null
);
alter table public.event_participants add primary key (id);
alter table public.event_participants enable row level security;
create table public.review_submissions (
  "id" uuid default gen_random_uuid() not null,
  "event_date" text,
  "reviewer_name" text,
  "participant_gender" text,
  "participant_number" text,
  "overall_satisfaction" text,
  "traffic_source" text,
  "has_after_interest" text,
  "first_choice" text,
  "second_choice" text,
  "third_choice" text,
  "choice_reason" text,
  "good_points" text,
  "improvement_points" text,
  "next_participation" text,
  "operation_consent" boolean default false not null,
  "contact_share_consent" boolean default false not null,
  "one_way_private_confirmed" boolean default false not null,
  "payload" jsonb not null,
  "created_at" timestamp with time zone default now() not null,
  "invite_kakao_id" text,
  "date_id" uuid,
  "reviewer_participant_id" uuid,
  "reviewer_submission_id" uuid,
  "reviewer_nickname" text,
  "first_choice_participant_id" uuid,
  "first_choice_name" text,
  "first_choice_nickname" text,
  "first_choice_kakao_id" text,
  "second_choice_participant_id" uuid,
  "second_choice_name" text,
  "second_choice_nickname" text,
  "second_choice_kakao_id" text,
  "third_choice_participant_id" uuid,
  "third_choice_name" text,
  "third_choice_nickname" text,
  "third_choice_kakao_id" text
);
alter table public.review_submissions add primary key (id);
alter table public.review_submissions enable row level security;
create table public.site_settings (
  "key" text not null,
  "enabled" boolean default false not null,
  "updated_at" timestamp with time zone default now() not null
);
alter table public.site_settings add primary key (key);
alter table public.site_settings enable row level security;
alter table public.application_submissions
 add foreign key (date_id) references public.dates(id) on delete set null,
 add foreign key (matched_with) references public.application_submissions(id),
 add check (selection_status in ('pending','selected','rejected'));
alter table public.event_participants
 add foreign key (date_id) references public.dates(id) on delete cascade,
 add foreign key (submission_id) references public.application_submissions(id) on delete cascade,
 add unique (date_id, submission_id),
 add check (attendance_status in ('pending','attended','absent'));
create unique index event_participants_date_number_idx on public.event_participants(date_id, participant_number)
 where participant_number is not null and participant_number <> '';
alter table public.dates add unique(program_type, event_date);
alter table public.review_submissions
 add foreign key (date_id) references public.dates(id) on delete set null,
 add foreign key (reviewer_submission_id) references public.application_submissions(id) on delete set null;
alter table public.review_submissions add foreign key (reviewer_participant_id) references public.event_participants(id) on delete set null;
alter table public.review_submissions add foreign key (first_choice_participant_id) references public.event_participants(id) on delete set null;
alter table public.review_submissions add foreign key (second_choice_participant_id) references public.event_participants(id) on delete set null;
alter table public.review_submissions add foreign key (third_choice_participant_id) references public.event_participants(id) on delete set null;
create table storage.objects(id uuid primary key default gen_random_uuid(), bucket_id text, name text);
alter table storage.objects enable row level security;
grant all on storage.objects to anon, authenticated, service_role;
create table cron.job(jobid bigint, schedule text, username text, active boolean, command text);
insert into cron.job values(1,'20 3 * * *','postgres',true,'select public.delete_expired_rejected_submissions();');
CREATE OR REPLACE FUNCTION public.rls_auto_enable()
 RETURNS event_trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE
  cmd record;
BEGIN
  FOR cmd IN
    SELECT *
    FROM pg_event_trigger_ddl_commands()
    WHERE command_tag IN ('CREATE TABLE', 'CREATE TABLE AS', 'SELECT INTO')
      AND object_type IN ('table','partitioned table')
  LOOP
     IF cmd.schema_name IS NOT NULL AND cmd.schema_name IN ('public') AND cmd.schema_name NOT IN ('pg_catalog','information_schema') AND cmd.schema_name NOT LIKE 'pg_toast%' AND cmd.schema_name NOT LIKE 'pg_temp%' THEN
      BEGIN
        EXECUTE format('alter table if exists %s enable row level security', cmd.object_identity);
        RAISE LOG 'rls_auto_enable: enabled RLS on %', cmd.object_identity;
      EXCEPTION
        WHEN OTHERS THEN
          RAISE LOG 'rls_auto_enable: failed to enable RLS on %', cmd.object_identity;
      END;
     ELSE
        RAISE LOG 'rls_auto_enable: skip % (either system schema or not in enforced list: %.)', cmd.object_identity, cmd.schema_name;
     END IF;
  END LOOP;
END;
$function$;

CREATE OR REPLACE FUNCTION public.is_application_admin()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select exists (
    select 1
    from public.admin_users
    where email = auth.email()
      and is_active = true
  );
$function$;

CREATE OR REPLACE FUNCTION public.delete_expired_rejected_submissions()
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  delete from public.application_submissions
  where selection_status = 'rejected'
    and rejected_at is not null
    and rejected_at < now() - interval '30 days';
$function$;

create view public.review_event_dates as  SELECT id,
    event_date,
    title,
    program_type,
    display_order
   FROM dates
  WHERE is_active = true
  ORDER BY display_order, created_at;
create view public.event_participant_public as  SELECT participant.id,
    participant.date_id,
    participant.submission_id,
    participant.participant_number,
    participant.nickname,
    submission.name,
    submission.kakao_id,
    submission.gender
   FROM event_participants participant
     JOIN application_submissions submission ON submission.id = participant.submission_id
  WHERE submission.selection_status = 'selected'::text;
create policy "Allow admins to read admin users" on public.admin_users as PERMISSIVE for SELECT to authenticated using (is_application_admin());
create policy "Allow admins to read submissions" on public.application_submissions as PERMISSIVE for SELECT to authenticated using (is_application_admin());
create policy "Allow admins to update submissions" on public.application_submissions as PERMISSIVE for UPDATE to authenticated using (is_application_admin()) with check (is_application_admin());
create policy "Allow authenticated application inserts" on public.application_submissions as PERMISSIVE for INSERT to authenticated with check (true);
create policy "Allow public application inserts" on public.application_submissions as PERMISSIVE for INSERT to anon with check (COALESCE(( SELECT site_settings.enabled
   FROM site_settings
  WHERE (site_settings.key = 'application_open'::text)), false));
create policy "Require open applications for anonymous inserts" on public.application_submissions as RESTRICTIVE for INSERT to anon with check (COALESCE(( SELECT site_settings.enabled
   FROM site_settings
  WHERE (site_settings.key = 'application_open'::text)), false));
create policy "Require open applications for authenticated inserts" on public.application_submissions as RESTRICTIVE for INSERT to authenticated with check (COALESCE(( SELECT site_settings.enabled
   FROM site_settings
  WHERE (site_settings.key = 'application_open'::text)), false));
create policy "Allow admins to manage dates" on public.dates as PERMISSIVE for ALL to authenticated using (is_application_admin()) with check (is_application_admin());
create policy "Allow public active date reads" on public.dates as PERMISSIVE for SELECT to anon using ((is_active = true));
create policy "Allow admins to manage event participants" on public.event_participants as PERMISSIVE for ALL to authenticated using (is_application_admin()) with check (is_application_admin());
create policy "Allow admins to read review submissions" on public.review_submissions as PERMISSIVE for SELECT to authenticated using (is_application_admin());
create policy "Allow public review inserts" on public.review_submissions as PERMISSIVE for INSERT to anon, authenticated with check (true);
create policy "Allow public application setting reads" on public.site_settings as PERMISSIVE for SELECT to anon, authenticated using ((key = 'application_open'::text));
create policy "Allow admins to read application files" on storage.objects as PERMISSIVE for SELECT to authenticated using (((bucket_id = 'application-files'::text) AND is_application_admin()));
create policy "Allow admins to update application files" on storage.objects as PERMISSIVE for UPDATE to authenticated using (((bucket_id = 'application-files'::text) AND is_application_admin())) with check (((bucket_id = 'application-files'::text) AND is_application_admin()));
create policy "Allow admins to upload application files" on storage.objects as PERMISSIVE for INSERT to authenticated with check (((bucket_id = 'application-files'::text) AND is_application_admin()));
create policy "Allow authenticated application file uploads" on storage.objects as PERMISSIVE for INSERT to authenticated with check ((bucket_id = 'application-files'::text));
create policy "Allow public application file uploads" on storage.objects as PERMISSIVE for INSERT to anon with check (((bucket_id = 'application-files'::text) AND COALESCE(( SELECT site_settings.enabled
   FROM site_settings
  WHERE (site_settings.key = 'application_open'::text)), false)));
create policy "Require open applications for anonymous file uploads" on storage.objects as RESTRICTIVE for INSERT to anon with check (((bucket_id <> 'application-files'::text) OR COALESCE(( SELECT site_settings.enabled
   FROM site_settings
  WHERE (site_settings.key = 'application_open'::text)), false)));
create policy "Require open applications for authenticated file uploads" on storage.objects as RESTRICTIVE for INSERT to authenticated with check (((bucket_id <> 'application-files'::text) OR ( SELECT is_application_admin() AS is_application_admin) OR COALESCE(( SELECT site_settings.enabled
   FROM site_settings
  WHERE (site_settings.key = 'application_open'::text)), false)));
grant all on all tables in schema public to service_role;
grant all on public.admin_users,public.review_submissions,public.dates,public.event_participants,public.event_participant_public,public.review_event_dates to anon,authenticated;
grant insert,truncate,references,trigger,maintain on public.application_submissions to anon;
grant all on public.application_submissions to authenticated;
grant select on public.site_settings to anon,authenticated;
grant update (preferred_date) on public.application_submissions to authenticated;
grant update (match_group) on public.application_submissions to authenticated;
grant update (matched_with) on public.application_submissions to authenticated;
grant update (admin_note) on public.application_submissions to authenticated;
grant update (score) on public.application_submissions to authenticated;
grant update (reviewed_at) on public.application_submissions to authenticated;
grant update (payment_status) on public.application_submissions to authenticated;
grant update (matching_status) on public.application_submissions to authenticated;
grant update (date_id) on public.application_submissions to authenticated;
grant update (selection_status) on public.application_submissions to authenticated;
grant update (rejected_at) on public.application_submissions to authenticated;
grant update (selected_at) on public.application_submissions to authenticated;
grant execute on function public.rls_auto_enable(), public.delete_expired_rejected_submissions() to public,anon,authenticated,service_role;
revoke all on function public.is_application_admin() from public,anon;
grant execute on function public.is_application_admin() to authenticated,service_role;
create event trigger ensure_rls on ddl_command_end when tag in ('CREATE TABLE','CREATE TABLE AS','SELECT INTO') execute function public.rls_auto_enable();
insert into public.site_settings(key,enabled) values('application_open',false);
-- Reproduce broad platform defaults so the migration must explicitly revoke them.
alter default privileges in schema public grant all on tables to anon,authenticated,service_role;
alter default privileges in schema public grant execute on functions to anon,authenticated,service_role;
