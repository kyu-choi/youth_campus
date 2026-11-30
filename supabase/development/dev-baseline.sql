-- REVIEW ONLY until the user approves DEV remote writes.
-- Target: youth-campus-dev / byxpuzwamddaemzdquwu ONLY.
-- Source: production catalog metadata, 2026-11-30. NO production row exports.
-- Apply via a client that verifies the MCP project_id before EVERY operation.
-- SQL cannot independently authenticate the network project ref. The empty-
-- schema guard below also prevents this bootstrap on the existing PROD schema.
-- Safe deviations: no broad web ALL/TRUNCATE/TRIGGER/REFERENCES/DELETE;
-- private participant View and public review INSERT stay closed until Phase 1-1;
-- cleanup uses INVOKER and owner/service_role only from the beginning.
-- Supabase auth/storage/roles and existing ensure_rls are NEVER replaced.
begin;
set local lock_timeout='5s';
set local statement_timeout='30s';
set local search_path=pg_catalog,public;
do $dev_guard$
begin
 if current_user<>'postgres' or current_database()<>'postgres' then
  raise exception 'Expected verified DEV postgres connection';
 end if;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace
   where n.nspname='public' and c.relkind in ('r','p','v','m'))
   or to_regnamespace('youth_campus_dev') is not null then
  raise exception 'Bootstrap requires empty DEV public schema; never reset existing data';
 end if;
 if not exists(select 1 from pg_event_trigger where evtname='ensure_rls'
   and evtenabled='O' and evtfoid='public.rls_auto_enable()'::regprocedure
   and pg_get_userbyid(evtowner)='postgres') then
  raise exception 'Expected platform ensure_rls; do not install a local stub';
 end if;
 if not (select relrowsecurity from pg_class where oid='storage.objects'::regclass) then
  raise exception 'Storage RLS must be enabled';
 end if;
end;
$dev_guard$;

create schema youth_campus_dev;
revoke all on schema youth_campus_dev from public,anon,authenticated;
create table youth_campus_dev.environment (
 project_id text primary key check(project_id='byxpuzwamddaemzdquwu'),
 purpose text not null,
 baseline_version text not null
);
alter table youth_campus_dev.environment enable row level security;
revoke all on youth_campus_dev.environment from public,anon,authenticated,service_role;
insert into youth_campus_dev.environment values
 ('byxpuzwamddaemzdquwu','synthetic development only','production-metadata-2026-11-30');

create table public."admin_users" (
  "email" text not null,
  "name" text,
  "is_active" boolean default true not null,
  "created_at" timestamp with time zone default now() not null
);
alter table public."admin_users" enable row level security;
revoke all on public."admin_users" from public,anon,authenticated;
create table public."dates" (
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
alter table public."dates" enable row level security;
revoke all on public."dates" from public,anon,authenticated;
create table public."application_submissions" (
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
alter table public."application_submissions" enable row level security;
revoke all on public."application_submissions" from public,anon,authenticated;
create table public."event_participants" (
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
alter table public."event_participants" enable row level security;
revoke all on public."event_participants" from public,anon,authenticated;
create table public."review_submissions" (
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
alter table public."review_submissions" enable row level security;
revoke all on public."review_submissions" from public,anon,authenticated;
create table public."site_settings" (
  "key" text not null,
  "enabled" boolean default false not null,
  "updated_at" timestamp with time zone default now() not null
);
alter table public."site_settings" enable row level security;
revoke all on public."site_settings" from public,anon,authenticated;
alter table public."admin_users" add constraint "admin_users_pkey" PRIMARY KEY (email);
alter table public."application_submissions" add constraint "application_submissions_pkey" PRIMARY KEY (id);
alter table public."dates" add constraint "dates_pkey" PRIMARY KEY (id);
alter table public."event_participants" add constraint "event_participants_pkey" PRIMARY KEY (id);
alter table public."review_submissions" add constraint "review_submissions_pkey" PRIMARY KEY (id);
alter table public."site_settings" add constraint "site_settings_pkey" PRIMARY KEY (key);
alter table public."application_submissions" add constraint "application_submissions_date_id_fkey" FOREIGN KEY (date_id) REFERENCES dates(id) ON DELETE SET NULL;
alter table public."application_submissions" add constraint "application_submissions_matched_with_fkey" FOREIGN KEY (matched_with) REFERENCES application_submissions(id);
alter table public."application_submissions" add constraint "application_submissions_selection_status_check" CHECK (selection_status = ANY (ARRAY['pending'::text, 'selected'::text, 'rejected'::text]));
alter table public."event_participants" add constraint "event_participants_attendance_status_check" CHECK (attendance_status = ANY (ARRAY['pending'::text, 'attended'::text, 'absent'::text]));
alter table public."event_participants" add constraint "event_participants_date_id_fkey" FOREIGN KEY (date_id) REFERENCES dates(id) ON DELETE CASCADE;
alter table public."event_participants" add constraint "event_participants_submission_id_fkey" FOREIGN KEY (submission_id) REFERENCES application_submissions(id) ON DELETE CASCADE;
alter table public."review_submissions" add constraint "review_submissions_date_id_fkey" FOREIGN KEY (date_id) REFERENCES dates(id) ON DELETE SET NULL;
alter table public."review_submissions" add constraint "review_submissions_first_choice_participant_id_fkey" FOREIGN KEY (first_choice_participant_id) REFERENCES event_participants(id) ON DELETE SET NULL;
alter table public."review_submissions" add constraint "review_submissions_reviewer_participant_id_fkey" FOREIGN KEY (reviewer_participant_id) REFERENCES event_participants(id) ON DELETE SET NULL;
alter table public."review_submissions" add constraint "review_submissions_reviewer_submission_id_fkey" FOREIGN KEY (reviewer_submission_id) REFERENCES application_submissions(id) ON DELETE SET NULL;
alter table public."review_submissions" add constraint "review_submissions_second_choice_participant_id_fkey" FOREIGN KEY (second_choice_participant_id) REFERENCES event_participants(id) ON DELETE SET NULL;
alter table public."review_submissions" add constraint "review_submissions_third_choice_participant_id_fkey" FOREIGN KEY (third_choice_participant_id) REFERENCES event_participants(id) ON DELETE SET NULL;
CREATE INDEX application_submissions_created_at_idx ON public.application_submissions USING btree (created_at DESC);
CREATE INDEX application_submissions_date_id_idx ON public.application_submissions USING btree (date_id);
CREATE INDEX application_submissions_gender_date_idx ON public.application_submissions USING btree (gender, preferred_date);
CREATE INDEX application_submissions_match_group_idx ON public.application_submissions USING btree (match_group);
CREATE INDEX application_submissions_matching_status_idx ON public.application_submissions USING btree (matching_status);
CREATE INDEX application_submissions_name_idx ON public.application_submissions USING btree (name);
CREATE INDEX application_submissions_payment_status_idx ON public.application_submissions USING btree (payment_status);
CREATE INDEX application_submissions_phone_idx ON public.application_submissions USING btree (phone);
CREATE INDEX application_submissions_preferred_date_idx ON public.application_submissions USING btree (preferred_date);
CREATE INDEX application_submissions_program_type_idx ON public.application_submissions USING btree (program_type);
CREATE INDEX application_submissions_selection_status_idx ON public.application_submissions USING btree (selection_status, rejected_at);
CREATE INDEX dates_active_order_idx ON public.dates USING btree (is_active, display_order, created_at);
CREATE UNIQUE INDEX dates_program_event_date_idx ON public.dates USING btree (program_type, event_date);
CREATE INDEX event_participants_date_idx ON public.event_participants USING btree (date_id, created_at);
CREATE UNIQUE INDEX event_participants_date_number_idx ON public.event_participants USING btree (date_id, participant_number) WHERE ((participant_number IS NOT NULL) AND (participant_number <> ''::text));
CREATE UNIQUE INDEX event_participants_date_submission_idx ON public.event_participants USING btree (date_id, submission_id);
CREATE INDEX review_submissions_created_at_idx ON public.review_submissions USING btree (created_at DESC);
CREATE INDEX review_submissions_event_date_idx ON public.review_submissions USING btree (event_date);
CREATE INDEX review_submissions_first_choice_idx ON public.review_submissions USING btree (first_choice);
CREATE INDEX review_submissions_participant_number_idx ON public.review_submissions USING btree (participant_number);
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
alter function public.delete_expired_rejected_submissions() security invoker;
alter function public.delete_expired_rejected_submissions() set search_path=pg_catalog;
revoke all on function public.delete_expired_rejected_submissions() from public,anon,authenticated;
grant execute on function public.delete_expired_rejected_submissions() to service_role;
revoke all on function public.is_application_admin() from public,anon;
grant execute on function public.is_application_admin() to authenticated,service_role;
-- Preserve the newer DEV platform implementation; only remove unused web ACL.
revoke all on function public.rls_auto_enable() from public,anon,authenticated,service_role;
create view public."event_participant_public" with(security_invoker=true) as  SELECT participant.id,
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
revoke all on public."event_participant_public" from public,anon,authenticated;
create view public."review_event_dates" with(security_invoker=true) as  SELECT id,
    event_date,
    title,
    program_type,
    display_order
   FROM dates
  WHERE is_active = true
  ORDER BY display_order, created_at;
revoke all on public."review_event_dates" from public,anon,authenticated;
create policy "Allow admins to read admin users" on "public"."admin_users" as PERMISSIVE for SELECT to "authenticated" using (is_application_admin());
create policy "Allow admins to read submissions" on "public"."application_submissions" as PERMISSIVE for SELECT to "authenticated" using (is_application_admin());
create policy "Allow admins to update submissions" on "public"."application_submissions" as PERMISSIVE for UPDATE to "authenticated" using (is_application_admin()) with check (is_application_admin());
create policy "Allow authenticated application inserts" on "public"."application_submissions" as PERMISSIVE for INSERT to "authenticated" with check (true);
create policy "Allow public application inserts" on "public"."application_submissions" as PERMISSIVE for INSERT to "anon" with check (COALESCE(( SELECT site_settings.enabled
   FROM site_settings
  WHERE (site_settings.key = 'application_open'::text)), false));
create policy "Require open applications for anonymous inserts" on "public"."application_submissions" as RESTRICTIVE for INSERT to "anon" with check (COALESCE(( SELECT site_settings.enabled
   FROM site_settings
  WHERE (site_settings.key = 'application_open'::text)), false));
create policy "Require open applications for authenticated inserts" on "public"."application_submissions" as RESTRICTIVE for INSERT to "authenticated" with check (COALESCE(( SELECT site_settings.enabled
   FROM site_settings
  WHERE (site_settings.key = 'application_open'::text)), false));
create policy "Allow admins to manage dates" on "public"."dates" as PERMISSIVE for ALL to "authenticated" using (is_application_admin()) with check (is_application_admin());
create policy "Allow public active date reads" on "public"."dates" as PERMISSIVE for SELECT to "anon" using ((is_active = true));
create policy "Allow admins to manage event participants" on "public"."event_participants" as PERMISSIVE for ALL to "authenticated" using (is_application_admin()) with check (is_application_admin());
create policy "Allow admins to read review submissions" on "public"."review_submissions" as PERMISSIVE for SELECT to "authenticated" using (is_application_admin());
create policy "Allow public review inserts" on "public"."review_submissions" as PERMISSIVE for INSERT to "anon", "authenticated" with check (true);
create policy "Allow public application setting reads" on "public"."site_settings" as PERMISSIVE for SELECT to "anon", "authenticated" using ((key = 'application_open'::text));
create policy "Allow admins to read application files" on "storage"."objects" as PERMISSIVE for SELECT to "authenticated" using (((bucket_id = 'application-files'::text) AND is_application_admin()));
create policy "Allow admins to update application files" on "storage"."objects" as PERMISSIVE for UPDATE to "authenticated" using (((bucket_id = 'application-files'::text) AND is_application_admin())) with check (((bucket_id = 'application-files'::text) AND is_application_admin()));
create policy "Allow admins to upload application files" on "storage"."objects" as PERMISSIVE for INSERT to "authenticated" with check (((bucket_id = 'application-files'::text) AND is_application_admin()));
create policy "Allow authenticated application file uploads" on "storage"."objects" as PERMISSIVE for INSERT to "authenticated" with check ((bucket_id = 'application-files'::text));
create policy "Allow public application file uploads" on "storage"."objects" as PERMISSIVE for INSERT to "anon" with check (((bucket_id = 'application-files'::text) AND COALESCE(( SELECT site_settings.enabled
   FROM site_settings
  WHERE (site_settings.key = 'application_open'::text)), false)));
create policy "Require open applications for anonymous file uploads" on "storage"."objects" as RESTRICTIVE for INSERT to "anon" with check (((bucket_id <> 'application-files'::text) OR COALESCE(( SELECT site_settings.enabled
   FROM site_settings
  WHERE (site_settings.key = 'application_open'::text)), false)));
create policy "Require open applications for authenticated file uploads" on "storage"."objects" as RESTRICTIVE for INSERT to "authenticated" with check (((bucket_id <> 'application-files'::text) OR ( SELECT is_application_admin() AS is_application_admin) OR COALESCE(( SELECT site_settings.enabled
   FROM site_settings
  WHERE (site_settings.key = 'application_open'::text)), false)));
-- App ACL ceiling; RLS authorization remains identical to source metadata.
grant all on public.application_submissions,public.review_submissions,public.event_participants,
 public.dates,public.admin_users,public.site_settings,public.event_participant_public,public.review_event_dates to service_role;
grant select on public.dates,public.site_settings,public.review_event_dates to anon,authenticated;
grant select on public.application_submissions,public.review_submissions,public.event_participants,public.admin_users to authenticated;
grant insert,update on public.dates,public.event_participants to authenticated;
grant update(payment_status,selection_status,matching_status,match_group,matched_with,admin_note,score,
 reviewed_at,date_id,preferred_date,rejected_at,selected_at,ai_character_photos) on public.application_submissions to authenticated;
-- Public application INSERT and review INSERT intentionally remain revoked in
-- this bootstrap; the reviewed Phase 1-1 migration installs its allowlists.
insert into public.site_settings(key,enabled) values('application_open',false);

-- Configuration only; no Storage objects/files are copied or created here.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
 values('application-files','application-files',false,10485760,null);

-- The full Phase 1-1 guard expects the production schedule/owner/command.
-- This is a REAL DEV cron job, not a cron table stub. It only sees DEV data.
-- No expired rejected fixtures are seeded; never call cleanup as a test.
create extension if not exists pg_cron with schema pg_catalog;
select cron.schedule('delete-expired-rejected-application-submissions','20 3 * * *',
 'select public.delete_expired_rejected_submissions();');
notify pgrst,'reload schema';
commit;
