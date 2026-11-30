-- TEST ONLY. Synthetic values, no production exports.
\set ON_ERROR_STOP on
do $$ begin
  if current_database() <> 'cheongchun_phase11_test' then
    raise exception 'Disposable test database required';
  end if;
end $$;
create schema test_private;
create function test_private.assert(ok boolean, label text) returns void
language plpgsql as $$ begin
  if ok is distinct from true then raise exception 'FAIL: %', label; end if;
end $$;
create function test_private.denied(statement text) returns void
language plpgsql as $$ begin
  begin
    execute statement;
  exception when insufficient_privilege then return;
  end;
  raise exception 'Expected insufficient_privilege';
end $$;
grant usage on schema test_private to anon, authenticated, service_role;
grant execute on all functions in schema test_private to anon, authenticated, service_role;

insert into public.admin_users(email) values('admin@example.invalid');
insert into public.dates(id,title,event_date,is_active) values
 ('10000000-0000-0000-0000-000000000001','Synthetic active','2099-01-01',true),
 ('10000000-0000-0000-0000-000000000002','Synthetic inactive','2099-01-02',false);
insert into public.application_submissions(id,date_id,name,kakao_id,gender,payload,selection_status,rejected_at) values
 ('20000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001','PRIVATE_FIXTURE_1','PRIVATE_CONTACT_1','남성','{}','selected',null),
 ('20000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000001','PRIVATE_FIXTURE_2','PRIVATE_CONTACT_2','여성','{}','selected',null),
 ('20000000-0000-0000-0000-000000000003','10000000-0000-0000-0000-000000000002','PRIVATE_FIXTURE_3','PRIVATE_CONTACT_3','여성','{}','selected',null),
 ('20000000-0000-0000-0000-000000000004','10000000-0000-0000-0000-000000000001','PRIVATE_FIXTURE_4',null,'남성','{}','pending',null),
 ('20000000-0000-0000-0000-000000000005',null,'PRIVATE_EXPIRED',null,null,'{}','rejected',now()-interval '31 days');
insert into public.event_participants(id,date_id,submission_id,participant_number,nickname) values
 ('30000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000001','남자 1번','PRIVATE_NICKNAME_1'),
 ('30000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000002','여자 1번','PRIVATE_NICKNAME_2'),
 ('30000000-0000-0000-0000-000000000003','10000000-0000-0000-0000-000000000002','20000000-0000-0000-0000-000000000003','여자 2번','PRIVATE_NICKNAME_3'),
 ('30000000-0000-0000-0000-000000000004','10000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000004','남자 2번','PRIVATE_NICKNAME_4');
insert into public.review_submissions(payload,reviewer_name,first_choice_name,first_choice_kakao_id)
 values('{}','OLD_REVIEW_FIXTURE','OLD_CHOICE_FIXTURE','OLD_CONTACT_FIXTURE');
insert into storage.objects(bucket_id,name) values('application-files','synthetic-existing-file');

-- Only synthetic fixtures are hashed; this is not a production audit query.
create function test_private.data_snapshot() returns jsonb language sql as $$
 select jsonb_build_object(
  'applications',(select jsonb_agg(to_jsonb(t) order by id) from public.application_submissions t),
  'reviews',(select jsonb_agg(to_jsonb(t) order by id) from public.review_submissions t),
  'participants',(select jsonb_agg(to_jsonb(t) order by id) from public.event_participants t),
  'dates',(select jsonb_agg(to_jsonb(t) order by id) from public.dates t),
  'admins',(select jsonb_agg(to_jsonb(t) order by email) from public.admin_users t),
  'settings',(select jsonb_agg(to_jsonb(t) order by key) from public.site_settings t),
  'storage',(select jsonb_agg(to_jsonb(t) order by id) from storage.objects t)
 );
$$;
create table test_private.before_migration as select test_private.data_snapshot() snapshot;
create table test_private.policy_before as
 select schemaname,tablename,policyname,permissive,roles,cmd,qual,with_check
 from pg_policies where tablename <> 'dates';
