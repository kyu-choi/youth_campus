begin;

create table if not exists public.site_settings (
  key text primary key,
  enabled boolean not null default false,
  updated_at timestamptz not null default now()
);

alter table public.site_settings enable row level security;

insert into public.site_settings (key, enabled)
values ('application_open', false)
on conflict (key) do update
set enabled = excluded.enabled,
    updated_at = now();

drop policy if exists "Allow public application setting reads"
  on public.site_settings;

create policy "Allow public application setting reads"
  on public.site_settings
  for select
  to anon, authenticated
  using (key = 'application_open');

revoke all on table public.site_settings from public, anon, authenticated;
grant select on table public.site_settings to anon, authenticated;

drop policy if exists "Allow public application inserts"
  on public.application_submissions;

create policy "Allow public application inserts"
  on public.application_submissions
  for insert
  to anon
  with check (
    coalesce(
      (select enabled
       from public.site_settings
       where key = 'application_open'),
      false
    )
  );

drop policy if exists "Require open applications for anonymous inserts"
  on public.application_submissions;

create policy "Require open applications for anonymous inserts"
  on public.application_submissions
  as restrictive
  for insert
  to anon
  with check (
    coalesce(
      (select enabled
       from public.site_settings
       where key = 'application_open'),
      false
    )
  );

drop policy if exists "Require open applications for authenticated inserts"
  on public.application_submissions;

create policy "Require open applications for authenticated inserts"
  on public.application_submissions
  as restrictive
  for insert
  to authenticated
  with check (
    coalesce(
      (select enabled
       from public.site_settings
       where key = 'application_open'),
      false
    )
  );

drop policy if exists "Allow public application file uploads"
  on storage.objects;

create policy "Allow public application file uploads"
  on storage.objects
  for insert
  to anon
  with check (
    bucket_id = 'application-files'
    and coalesce(
      (select enabled
       from public.site_settings
       where key = 'application_open'),
      false
    )
  );

drop policy if exists "Require open applications for anonymous file uploads"
  on storage.objects;

create policy "Require open applications for anonymous file uploads"
  on storage.objects
  as restrictive
  for insert
  to anon
  with check (
    bucket_id <> 'application-files'
    or coalesce(
      (select enabled
       from public.site_settings
       where key = 'application_open'),
      false
    )
  );

drop policy if exists "Require open applications for authenticated file uploads"
  on storage.objects;

create policy "Require open applications for authenticated file uploads"
  on storage.objects
  as restrictive
  for insert
  to authenticated
  with check (
    bucket_id <> 'application-files'
    or (select public.is_application_admin())
    or coalesce(
      (select enabled
       from public.site_settings
       where key = 'application_open'),
      false
    )
  );

notify pgrst, 'reload schema';

commit;
