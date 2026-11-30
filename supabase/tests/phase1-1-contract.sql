-- TEST ONLY. Run AFTER baseline, fixtures, and the new migration in a local DB.
\set ON_ERROR_STOP on
do $$ begin
 if current_database() <> 'cheongchun_phase11_test' then
   raise exception 'Disposable test database required';
 end if;
end $$;
begin;
select test_private.assert(test_private.data_snapshot() = (select snapshot from test_private.before_migration), 'all preexisting synthetic data preserved byte-for-byte');
select test_private.assert(not exists (
 (select * from test_private.policy_before except select schemaname,tablename,policyname,permissive,roles,cmd,qual,with_check from pg_policies where tablename <> 'dates')
 union all
 (select schemaname,tablename,policyname,permissive,roles,cmd,qual,with_check from pg_policies where tablename <> 'dates' except select * from test_private.policy_before)
), 'private and Storage RLS unchanged');
select test_private.assert((select bool_and('security_invoker=true' = any(reloptions)) from pg_class where oid in ('public.event_participant_public'::regclass,'public.review_event_dates'::regclass)), 'both views invoke caller permissions');
select test_private.assert((select not prosecdef from pg_proc where oid='public.delete_expired_rejected_submissions()'::regprocedure), 'cleanup is invoker');

-- Local-only adversarial fixture changes, reverted before other contracts.
savepoint public_rpc_privacy;
update public.event_participants set participant_number='FIXTURE_NAME / 01012345678 / fixture@example.invalid'
 where id='30000000-0000-0000-0000-000000000001';
set local role anon;
select test_private.assert((select count(*)=1 from public.get_review_participants('10000000-0000-0000-0000-000000000001')), 'free text participant number is withheld');
reset role;
update public.event_participants set participant_number='남자 1번'
 where id='30000000-0000-0000-0000-000000000001';
update public.application_submissions set date_id='10000000-0000-0000-0000-000000000002'
 where id='20000000-0000-0000-0000-000000000001';
set local role anon;
select test_private.assert((select count(*)=1 from public.get_review_participants('10000000-0000-0000-0000-000000000001')), 'cross-event application relation is withheld');
reset role;
update public.application_submissions set date_id=null
 where id='20000000-0000-0000-0000-000000000001';
set local role anon;
select test_private.assert((select count(*)=1 from public.get_review_participants('10000000-0000-0000-0000-000000000001')), 'null application event is withheld');
reset role;
rollback to savepoint public_rpc_privacy;

-- Check PUBLIC and inherited privileges through effective privilege helpers.
do $$ declare r text; t text; c text; begin
 foreach r in array array['anon','authenticated'] loop
  foreach t in array array['application_submissions','review_submissions','event_participants','dates','admin_users','site_settings','event_participant_public','review_event_dates'] loop
   perform test_private.assert(not has_table_privilege(r,'public.'||t,'TRUNCATE,TRIGGER,DELETE,MAINTAIN'), 'no dangerous table privilege '||r||' '||t);
   perform test_private.assert(not has_any_column_privilege(r,'public.'||t,'REFERENCES'), 'no REFERENCES '||r||' '||t);
  end loop;
  foreach c in array array['id','created_at','payment_status','selection_status','matching_status','match_group','matched_with','admin_note','score','reviewed_at','rejected_at','selected_at','ai_character_photos'] loop
   perform test_private.assert(not has_column_privilege(r,'public.application_submissions',c,'INSERT'),'no administrative INSERT '||r||' '||c);
  end loop;
  perform test_private.assert(not has_function_privilege(r,'public.delete_expired_rejected_submissions()','EXECUTE'),'no web cleanup execute '||r);
  perform test_private.assert(not has_function_privilege(r,'public.rls_auto_enable()','EXECUTE'),'no web event trigger execute '||r);
 end loop;
end $$;

set local role anon;
select test_private.denied('select * from public.event_participant_public');
select test_private.denied('select name,kakao_id from public.application_submissions');
select test_private.denied('select * from public.event_participants');
select test_private.denied('select public.delete_expired_rejected_submissions()');
select test_private.denied('select public.is_application_admin()');
select test_private.assert((select count(*)=2 from public.get_review_participants('10000000-0000-0000-0000-000000000001')), 'public selected numbered participants');
select test_private.assert((select count(*)=0 from public.get_review_participants('10000000-0000-0000-0000-000000000002')), 'inactive event hidden');
select test_private.assert((select count(*)=0 from public.get_review_participants(null)), 'null event returns nothing');
select test_private.assert((select count(*)=0 from public.get_review_participants('10000000-0000-0000-0000-000000000099')), 'unknown event returns nothing');
select test_private.assert((select bool_and(array(select jsonb_object_keys(to_jsonb(p))) = array['id','gender','participant_number']) from public.get_review_participants('10000000-0000-0000-0000-000000000001') p), 'public fields only');
select test_private.assert((select count(*)=1 from public.review_event_dates), 'active event View works');
select test_private.denied($s$insert into public.application_submissions(payload,name) values('{}','synthetic closed')$s$);
select test_private.denied($s$insert into storage.objects(bucket_id,name) values('application-files','denied-anon')$s$);
select test_private.denied($s$update public.site_settings set enabled=true where key='application_open'$s$);
insert into public.review_submissions(payload,date_id,reviewer_name,invite_kakao_id,participant_number,reviewer_participant_id,first_choice,first_choice_participant_id)
 values('{}','10000000-0000-0000-0000-000000000001','SELF_REPORTED','SELF_CONTACT','남자 1번','30000000-0000-0000-0000-000000000001','여자 1번','30000000-0000-0000-0000-000000000002');
select test_private.denied($s$insert into public.review_submissions(payload,first_choice_kakao_id) values('{}','forged')$s$);
select test_private.denied($s$insert into public.review_submissions(payload,reviewer_submission_id) values('{}','20000000-0000-0000-0000-000000000001')$s$);
reset role;

-- A signed-in non-admin has the same SQL role as an admin; RLS denies the rows.
set local request.jwt.claims = '{"sub":"40000000-0000-0000-0000-000000000001","email":"regular@example.invalid","role":"authenticated"}';
set local role authenticated;
select test_private.assert(not public.is_application_admin(), 'regular user is not admin');
select test_private.assert((select count(*)=0 from public.application_submissions), 'regular cannot read applications');
select test_private.assert((select count(*)=0 from public.event_participant_public), 'regular cannot read private View');
select test_private.assert((select count(*)=0 from public.event_participants), 'regular cannot read participants');
select test_private.assert((select count(*)=0 from public.review_submissions), 'regular cannot read reviews');
select test_private.assert((select count(*)=0 from public.admin_users), 'regular cannot read admin list');
select test_private.denied($s$update public.admin_users set is_active=true where email='regular@example.invalid'$s$);
select test_private.assert((select count(*)=1 from public.review_event_dates), 'regular can read active dates');
insert into public.review_submissions(payload,reviewer_name,participant_number) values('{}','REGULAR_SYNTHETIC','남자 1번');
with changed as (update public.application_submissions set payment_status='paid', selection_status='selected',matching_status='matched',admin_note='forged' returning id)
 select test_private.assert(count(*)=0,'regular UPDATE affects no rows') from changed;
select test_private.denied($s$insert into public.event_participants(date_id,submission_id) values('10000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000005')$s$);
select test_private.denied('select public.delete_expired_rejected_submissions()');
select test_private.denied($s$insert into public.application_submissions(payload,name) values('{}','synthetic closed')$s$);
select test_private.denied($s$insert into storage.objects(bucket_id,name) values('application-files','denied-auth')$s$);
reset role;

set local request.jwt.claims = '{"email":"admin@example.invalid","role":"authenticated"}';
set local role authenticated;
select test_private.assert(not public.is_application_admin(), 'email alone without Auth UUID is insufficient');
reset role;
update public.admin_users set is_active=false where email='admin@example.invalid';
set local request.jwt.claims = '{"sub":"40000000-0000-0000-0000-000000000002","email":"admin@example.invalid","role":"authenticated"}';
set local role authenticated;
select test_private.assert(not public.is_application_admin(), 'inactive admin denied');
reset role;
update public.admin_users set is_active=true where email='admin@example.invalid';

set local request.jwt.claims = '{"sub":"40000000-0000-0000-0000-000000000002","email":"admin@example.invalid","role":"authenticated"}';
set local role authenticated;
select test_private.assert(public.is_application_admin(), 'active admin recognized');
select test_private.assert((select count(*)=5 from public.application_submissions), 'admin reads applications');
select test_private.assert((select count(*)=3 from public.event_participant_public), 'admin private View preserves names and contacts');
select test_private.assert((select count(*)=3 from public.review_submissions), 'admin reads old and new reviews');
with changed as (update public.application_submissions set payment_status='paid', selection_status='selected',matching_status='matched',admin_note='synthetic',ai_character_photos='[]' where id='20000000-0000-0000-0000-000000000001' returning id)
 select test_private.assert(count(*)=1,'admin state/file UPDATE works') from changed;
insert into public.event_participants(date_id,submission_id,attendance_status)
 values('10000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000001','pending')
 on conflict(date_id,submission_id) do update set attendance_status=excluded.attendance_status;
update public.dates set title='Synthetic admin edit' where id='10000000-0000-0000-0000-000000000001';
insert into storage.objects(bucket_id,name) values('application-files','allowed-admin');
select test_private.denied('select public.delete_expired_rejected_submissions()');
reset role;

-- Simulate reopening ONLY inside this disposable transaction. No production SQL.
update public.site_settings set enabled=true where key='application_open';
set local role anon;
insert into public.application_submissions(payload,name,program_type) values('{}','allowlisted','1:1 카톡 소개팅');
select test_private.denied($s$insert into public.application_submissions(payload,payment_status) values('{}','paid')$s$);
select test_private.denied($s$insert into public.application_submissions(payload,selection_status) values('{}','selected')$s$);
select test_private.denied($s$insert into public.application_submissions(payload,matching_status) values('{}','matched')$s$);
select test_private.denied($s$insert into public.application_submissions(payload,admin_note) values('{}','forged')$s$);
reset role;
set local request.jwt.claims = '{"sub":"40000000-0000-0000-0000-000000000001","email":"regular@example.invalid","role":"authenticated"}';
set local role authenticated;
insert into public.application_submissions(payload,name) values('{}','allowlisted-auth');
select test_private.denied($s$insert into public.application_submissions(payload,payment_status) values('{}','paid')$s$);
select test_private.denied($s$insert into public.application_submissions(payload,selection_status) values('{}','selected')$s$);
select test_private.denied($s$insert into public.application_submissions(payload,matching_status) values('{}','matched')$s$);
select test_private.denied($s$insert into public.application_submissions(payload,admin_note) values('{}','forged')$s$);
reset role;
update public.site_settings set enabled=false where key='application_open';
select test_private.assert((select bool_and(payment_status='unpaid' and selection_status='pending' and matching_status is null) from public.application_submissions where name like 'allowlisted%'),'administrative defaults');

-- This calls cleanup ONLY against synthetic local fixtures, never production.
set local role service_role;
select public.delete_expired_rejected_submissions();
reset role;
select test_private.assert((select count(*)=0 from public.application_submissions where id='20000000-0000-0000-0000-000000000005'), 'maintenance role cleanup works');
create table public.synthetic_event_trigger_probe(id integer);
select test_private.assert((select relrowsecurity from pg_class where oid='public.synthetic_event_trigger_probe'::regclass), 'ensure_rls still works');
rollback;
select test_private.assert(test_private.data_snapshot() = (select snapshot from test_private.before_migration), 'test transaction rolled back completely');
\echo 'Phase 1-1 SQL contracts passed'
