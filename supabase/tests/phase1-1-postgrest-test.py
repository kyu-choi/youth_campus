"""Local HTTP contracts; stdlib only. Auth helpers and Storage are SQL stubs.

Requires an unapplied synthetic baseline+fixtures in a disposable loopback DB.
Set PHASE11_PSQL and PHASE11_POSTGREST to existing executable paths.
Never connects to Supabase or accepts a remote database/API URL.
"""
import base64
import hashlib
import hmac
import json
import os
from pathlib import Path
import secrets
import subprocess
import time
import urllib.error
import urllib.request

ROOT = Path(__file__).resolve().parents[2]
PSQL = os.environ['PHASE11_PSQL']
POSTGREST = os.environ['PHASE11_POSTGREST']
BASE = 'http://127.0.0.1:55432'
MIGRATION = (ROOT / 'supabase/migrations/20261130115736_phase1_1_access_privacy.sql').read_text(encoding='utf-8')
WORK = ROOT / '.cache/phase1-1-final'
WORK.mkdir(parents=True, exist_ok=True)


def sql(statement, expected_error=None):
    result = subprocess.run([PSQL, '-X', '-h', '127.0.0.1', '-p', '55431', '-U', 'postgres',
                             '-d', 'cheongchun_phase11_test', '-v', 'ON_ERROR_STOP=1', '-qAt'],
                            input=statement, text=True, encoding='utf-8', capture_output=True, cwd=ROOT)
    if expected_error:
        assert result.returncode != 0 and expected_error in result.stderr, result.stderr[-1600:]
    else:
        assert result.returncode == 0, result.stderr[-1600:]
    return result.stdout.strip()


def request(path, method='GET', body=None, token=None, headers=None):
    request_headers = {'Content-Type': 'application/json', **(headers or {})}
    if token:
        request_headers['Authorization'] = 'Bearer ' + token
    req = urllib.request.Request(BASE + path, method=method, headers=request_headers,
                                 data=None if body is None else json.dumps(body).encode())
    try:
        response = urllib.request.urlopen(req, timeout=6)
    except urllib.error.HTTPError as error:
        response = error
    raw = response.read()
    return response.status, json.loads(raw) if raw else None


def jwt(secret, email, sub):
    encode = lambda value: base64.urlsafe_b64encode(json.dumps(value, separators=(',', ':')).encode()).rstrip(b'=')
    unsigned = encode({'alg': 'HS256', 'typ': 'JWT'}) + b'.' + encode({
        'role': 'authenticated', 'email': email, 'sub': sub, 'exp': int(time.time()) + 3600})
    signature = base64.urlsafe_b64encode(hmac.new(secret.encode(), unsigned, hashlib.sha256).digest()).rstrip(b'=')
    return (unsigned + b'.' + signature).decode()


assert sql('select current_database();') == 'cheongchun_phase11_test'
assert sql("select to_regprocedure('public.get_review_participants(uuid)') is null;") == 't', 'Use an unapplied disposable baseline'

# Each failure closes/rolls back its connection, preserving synthetic baseline.
guard_cases = [
    ('application open', "update public.site_settings set enabled=true where key='application_open';", 'Applications must remain closed'),
    ('restrictive condition', 'alter policy "Require open applications for anonymous inserts" on public.application_submissions with check(true);', 'RLS policy definition/role drift'),
    ('restrictive roles', 'alter policy "Require open applications for anonymous file uploads" on storage.objects to authenticated;', 'RLS policy definition/role drift'),
    ('Storage RLS', 'alter table storage.objects disable row level security;', 'storage.objects RLS must be enabled'),
    ('admin WITH CHECK', 'alter policy "Allow admins to update submissions" on public.application_submissions with check(true);', 'RLS policy definition/role drift'),
    ('additional public SELECT', 'create policy synthetic_leak on public.event_participants for select to anon using(true);', 'RLS policy definition/role drift'),
    ('elevated web role', 'alter role authenticated bypassrls;', 'Unexpected apply role or web role'),
    ('inherited service role', 'grant service_role to authenticated;', 'Unexpected apply role or web role'),
    ('function owner', 'alter function public.is_application_admin() owner to authenticated;', 'Unexpected function owner/overload'),
    ('unexpected overload', 'create function public.get_review_participants(text) returns text language sql as $$ select $1 $$;', 'Unexpected function owner/overload'),
    ('changed cron', "update cron.job set schedule='* * * * *';", 'Expected unchanged postgres cleanup schedule'),
    ('changed View', 'alter view public.event_participant_public owner to service_role;', 'Unexpected private/public View definition or owner'),
]
for name, tamper, message in guard_cases:
    sql('begin;\n' + tamper + '\n' + MIGRATION, expected_error=message)
for name, tamper, message in [
    ('hidden column SELECT', 'grant select(name) on public.application_submissions to anon;', 'Unexpected effective column privilege'),
    ('administrative INSERT', 'grant insert(admin_note) on public.application_submissions to anon;', 'Unexpected effective column privilege'),
    ('PUBLIC EXECUTE', 'grant execute on function public.delete_expired_rejected_submissions() to public;', 'Unexpected effective function'),
]:
    sql(MIGRATION.replace('do $verify$', tamper + '\ndo $verify$'), expected_error=message)
print('Guard negative tests: 15 expected failures with rollback')

sql("""do $$ begin
 if not exists(select 1 from pg_roles where rolname='phase11_authenticator') then
  create role phase11_authenticator login noinherit;
 end if;
end $$;
grant anon,authenticated,service_role to phase11_authenticator;""")
secret = secrets.token_urlsafe(48)
config = WORK / 'postgrest.conf'
config.write_text('\n'.join([
    'db-uri = "postgresql://phase11_authenticator@127.0.0.1:55431/cheongchun_phase11_test"',
    'db-schemas = "public,storage"', 'db-anon-role = "anon"', 'db-config = false',
    'db-channel = "pgrst"', 'db-channel-enabled = true',
    'server-host = "127.0.0.1"', 'server-port = 55432', 'log-level = "error"',
    'jwt-secret = "' + secret + '"']), encoding='utf-8')
regular = jwt(secret, 'regular@example.invalid', '40000000-0000-0000-0000-000000000001')
admin = jwt(secret, 'admin@example.invalid', '40000000-0000-0000-0000-000000000002')
log = (WORK / 'postgrest.log').open('w', encoding='utf-8')
server = subprocess.Popen([POSTGREST, str(config)], stdout=log, stderr=log, cwd=ROOT,
                           creationflags=getattr(subprocess, 'CREATE_NO_WINDOW', 0))
try:
    for attempt in range(40):
        try:
            if request('/review_event_dates')[0] == 200:
                break
        except OSError:
            pass
        time.sleep(.25)
    else:
        raise AssertionError('Local PostgREST did not become ready')

    status, body = request('/rpc/get_review_participants', 'POST', {'p_date_id': None})
    assert status == 404 and body['code'] == 'PGRST202', (status, body)
    # A legacy frontend request works only on the legacy synthetic database.
    status, body = request('/event_participant_public?select=id,date_id,submission_id,participant_number,nickname,name,kakao_id,gender')
    assert status == 200 and len(body) == 3, (status, body)
    sql(MIGRATION)
    for attempt in range(40):
        status, body = request('/rpc/get_review_participants', 'POST', {'p_date_id': None})
        if status == 200:
            break
        time.sleep(.25)
    assert (status, body) == (200, []), (status, body)
    print('Schema cache: missing RPC -> migration NOTIFY -> usable RPC, without server restart')

    event = '10000000-0000-0000-0000-000000000001'
    person = '20000000-0000-0000-0000-000000000001'
    for token in [None, regular, admin]:
        status, body = request('/rpc/get_review_participants', 'POST', {'p_date_id': event}, token)
        assert status == 200 and len(body) == 2, (status, body)
        assert all(set(row) == {'id', 'participant_number', 'gender'} for row in body)
    for event_id in [None, '10000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-000000000099']:
        assert request('/rpc/get_review_participants', 'POST', {'p_date_id': event_id}) == (200, [])
    status, body = request('/rpc/get_review_participants?select=name', 'POST', {'p_date_id': event})
    assert status == 400 and body['code'] == '42703', (status, body)
    assert request('/event_participant_public?select=name,kakao_id')[0] == 401
    assert request('/event_participant_public', token=regular) == (200, [])
    assert request('/application_submissions', token=regular) == (200, [])
    assert request('/rpc/is_application_admin', 'POST', {}, regular) == (200, False)
    assert request('/rpc/is_application_admin', 'POST', {}, admin) == (200, True)
    for token in [None, regular, admin]:
        status, body = request('/rpc/delete_expired_rejected_submissions', 'POST', {}, token)
        assert status in (401, 403) and body['code'] == '42501', (status, body)
    status, body = request('/application_submissions', token=admin)
    assert status == 200 and len(body) == 5
    assert request('/application_submissions?id=eq.' + person, 'PATCH',
                   {'payment_status': 'paid', 'selection_status': 'selected'}, admin)[0] == 204
    status, body = request('/application_submissions?id=eq.' + person, 'PATCH',
                           {'admin_note': 'FORGED'}, regular, {'Prefer': 'return=representation'})
    assert (status, body) == (200, [])
    assert request('/dates?id=eq.' + event, 'PATCH', {'title': 'Synthetic HTTP admin edit'}, admin)[0] == 204
    status, body = request('/event_participants?on_conflict=date_id,submission_id', 'POST', {
        'date_id': event, 'submission_id': person, 'attendance_status': 'pending'}, admin,
        {'Prefer': 'resolution=merge-duplicates'})
    assert status in (200, 201), (status, body)
    for token in [None, regular]:
        assert request('/review_submissions', 'POST', {'payload': {}, 'reviewer_name': 'SELF_REPORTED',
            'invite_kakao_id': 'SELF_CONTACT', 'participant_number': '남자 1번'}, token)[0] == 201
        assert request('/application_submissions', 'POST', {'payload': {}, 'name': 'CLOSED'}, token)[0] in (401, 403)
    # Locally simulate an open application to separate column ACLs from closure RLS.
    sql("update public.site_settings set enabled=true where key='application_open';")
    try:
        for token in [None, regular]:
            assert request('/application_submissions', 'POST', {'payload': {}, 'name': 'SYNTHETIC_ALLOWED'}, token)[0] == 201
            for column, value in [('payment_status', 'paid'), ('selection_status', 'selected'),
                                  ('matching_status', 'matched'), ('admin_note', 'FORGED')]:
                status, body = request('/application_submissions', 'POST', {'payload': {}, column: value}, token)
                assert status in (401, 403) and body['code'] == '42501', (status, body)
    finally:
        sql("update public.site_settings set enabled=false where key='application_open';")
    # PostgREST over a stub storage.objects table tests RLS, NOT Storage file API.
    for token in [None, regular]:
        assert request('/objects', 'POST', {'bucket_id': 'application-files', 'name': 'denied'}, token,
                       {'Content-Profile': 'storage'})[0] in (401, 403)
    assert request('/objects', 'POST', {'bucket_id': 'application-files', 'name': 'synthetic-admin'}, admin,
                   {'Content-Profile': 'storage'})[0] == 201
    assert request('/objects', token=admin, headers={'Accept-Profile': 'storage'})[0] == 200
    print('HTTP contracts passed: anon/regular/admin JWT roles, RPC privacy, admin read/update/upsert, reviews, column grants, closure and stub Storage RLS')
    print('Auth login/token refresh and Storage file upload/signed URL remain UNTESTED')
finally:
    server.terminate()
    server.wait(timeout=10)
    log.close()
    config.unlink(missing_ok=True)
