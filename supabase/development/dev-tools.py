"""DEV-only tooling, Python stdlib. Remote writes require prior user approval.

No SQL is applied by this tool. SQL application uses the reviewed files + MCP
project_id guard or the psql wrapper. Secrets are read locally, never printed.
"""
import argparse
import base64
from datetime import datetime, timezone
import functools
import getpass
import hashlib
import http.server
import json
import os
from pathlib import Path
import re
import secrets
import shutil
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request
import uuid

ROOT = Path(__file__).resolve().parents[2]
DEV_ID = 'byxpuzwamddaemzdquwu'
PROD_ID = 'zvyjsibehrbpcmeztkln'
DEV_URL = 'https://' + DEV_ID + '.supabase.co'
MANIFEST = Path(__file__).with_name('environment.json')
CACHE = ROOT / '.cache/youth-campus-dev'
CONFIG_PATH = Path('src/js/config/supabase-config.js')


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def write_status(state, checks=None):
    CACHE.mkdir(parents=True, exist_ok=True)
    (CACHE / 'integration-status.json').write_text(
        json.dumps({'projectId':DEV_ID,'state':state,'checks':checks or []})+'\n',encoding='utf-8')


def load_environment(project_id, path=MANIFEST):
    require(project_id == DEV_ID and project_id != PROD_ID, 'Refusing target: DEV project ID required')
    config = json.loads(path.read_text(encoding='utf-8'))
    expected_keys = {'schemaVersion','environment','projectName','projectId','url','publishableKey',
                     'productionProjectId','publicDirectory','localPort','phase1Migration','phase1Sha256'}
    require(set(config) == expected_keys, 'Unexpected manifest fields; no secrets are allowed')
    require(config['schemaVersion'] == 1 and config['environment'] == 'development', 'Invalid DEV manifest')
    require(config['projectId'] == DEV_ID and config['url'] == DEV_URL, 'DEV URL/ref mismatch')
    require(config['projectName'] == 'youth-campus-dev' and config['productionProjectId'] == PROD_ID, 'Environment identity changed')
    require(config['publishableKey'].startswith('sb_publishable_'), 'Browser requires a publishable key')
    require(config['publicDirectory'] == '.cache/youth-campus-dev/public', 'Unexpected public output path')
    migration = (ROOT / config['phase1Migration']).resolve()
    require(migration == ROOT / 'supabase/migrations/20261130115736_phase1_1_access_privacy.sql', 'Unexpected migration path')
    require(hashlib.sha256(migration.read_bytes()).hexdigest() == config['phase1Sha256'], 'Reviewed migration hash changed')
    return config


def validate_api_url(url):
    parsed = urllib.parse.urlsplit(url)
    require(parsed.scheme == 'https' and parsed.netloc == DEV_ID + '.supabase.co', 'Refusing non-DEV API origin')
    require(not parsed.username and not parsed.password and not parsed.fragment, 'Unsafe API URL')
    return url


def decode_jwt(value):
    try:
        part = value.split('.')[1]
        return json.loads(base64.urlsafe_b64decode(part + '=' * (-len(part) % 4)))
    except (ValueError, IndexError, UnicodeError):
        raise RuntimeError('Invalid JWT format') from None


def validate_secret(value):
    require(bool(value), 'DEV server secret is required locally, never in chat')
    if value.startswith('sb_secret_'):
        return value  # Opaque key: the DEV server validates its project binding.
    claims = decode_jwt(value)
    require(claims.get('ref') == DEV_ID and claims.get('role') == 'service_role', 'Not a DEV service-role key')
    return value


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        raise RuntimeError('API redirect refused; credentials must stay on DEV origin')


class DevApi:
    def __init__(self, config, server_secret=None):
        self.config = config
        self.server_secret = validate_secret(server_secret) if server_secret else None
        self.opener = urllib.request.build_opener(NoRedirect())
        self.run_state = None
        self.sessions = {}
        self.browser_users = {}

    def request(self, path, method='GET', body=None, token=None, server=False, headers=None, raw=False):
        # Validate every request, including signed URL downloads. Never accept a
        # caller-supplied host, Authorization header, or redirect destination.
        url = validate_api_url(DEV_URL + path if path.startswith('/') else path)
        require(not server or self.server_secret is not None, 'Missing DEV server secret')
        key = self.server_secret if server else self.config['publishableKey']
        extra = headers or {}
        require(not any(k.lower() in ('authorization','apikey','host') for k in extra), 'Protected header override refused')
        request_headers = {'apikey': key, 'User-Agent': 'youth-campus-dev-test/1', **extra}
        if token:
            claims = decode_jwt(token)
            require(claims.get('iss') == DEV_URL + '/auth/v1' and claims.get('role') == 'authenticated', 'Not a DEV user JWT')
            request_headers['Authorization'] = 'Bearer ' + token
        elif server and not key.startswith('sb_secret_'):
            request_headers['Authorization'] = 'Bearer ' + key  # Legacy JWT only.
        data = body
        if body is not None and not isinstance(body, bytes):
            data = json.dumps(body).encode('utf-8')
            request_headers.setdefault('Content-Type', 'application/json')
        req = urllib.request.Request(url, data=data, headers=request_headers, method=method)
        try:
            response = self.opener.open(req, timeout=25)
        except urllib.error.HTTPError as error:
            response = error
        except (OSError, urllib.error.URLError):
            raise RuntimeError('DEV network request failed; no response payload logged') from None
        with response:
            value = response.read()
            if raw:
                return response.status, value
            try:
                return response.status, json.loads(value) if value else None
            except ValueError:
                raise RuntimeError('Unexpected DEV API response format') from None

    def expect(self, path, method='GET', body=None, expected=(200,), **kwargs):
        status, value = self.request(path, method, body, **kwargs)
        require(status in expected, 'DEV API contract failed: ' + method + ' ' + path.split('?')[0] + ' HTTP ' + str(status))
        return value


def prepare_public(config):
    source = ROOT / 'public'
    destination = CACHE / 'public'
    require(destination.resolve().is_relative_to(CACHE.resolve()), 'Output escaped DEV cache')
    for item in source.rglob('*'):
        require(not item.is_symlink(), 'Refusing symlink in public source')
    source_hash = hashlib.sha256((source / CONFIG_PATH).read_bytes()).hexdigest()
    destination.mkdir(parents=True, exist_ok=True)
    # Copy only public deployment assets, never .env/server files/docs/SQL.
    shutil.copytree(source, destination, dirs_exist_ok=True)
    original = (source / CONFIG_PATH).read_text(encoding='utf-8')
    require('https://' + PROD_ID + '.supabase.co' in original, 'Production source config identity changed')
    updated, url_count = re.subn(r'url:\s*"[^"]+"', 'url: ' + json.dumps(config['url']), original)
    updated, key_count = re.subn(r'anonKey:\s*"[^"]+"', 'anonKey: ' + json.dumps(config['publishableKey']), updated)
    require(url_count == key_count == 1, 'Unexpected static Supabase config format')
    guard = """// Generated DEV-only copy. Production public/ is never edited.
if (!["localhost", "127.0.0.1"].includes(window.location.hostname)) {
  throw new Error("DEV copy must be served on localhost");
}
"""
    (destination / CONFIG_PATH).write_text(guard + updated, encoding='utf-8')
    require(hashlib.sha256((source / CONFIG_PATH).read_bytes()).hexdigest() == source_hash, 'Production config changed')
    (CACHE / 'public-copy.json').write_text(json.dumps({
        'projectId': DEV_ID, 'sourceConfigSha256': source_hash,
        'copyConfigSha256': hashlib.sha256((destination / CONFIG_PATH).read_bytes()).hexdigest(),
    }, indent=2) + '\n', encoding='utf-8')
    verify_public(config)
    return destination


def verify_public(config):
    destination = CACHE / 'public'
    marker = json.loads((CACHE / 'public-copy.json').read_text(encoding='utf-8'))
    require(marker['projectId'] == DEV_ID, 'DEV copy marker mismatch')
    require(hashlib.sha256((ROOT / 'public' / CONFIG_PATH).read_bytes()).hexdigest() == marker['sourceConfigSha256'], 'Rebuild DEV copy after source config changes')
    text = (destination / CONFIG_PATH).read_text(encoding='utf-8')
    require(hashlib.sha256((destination / CONFIG_PATH).read_bytes()).hexdigest() == marker['copyConfigSha256'], 'DEV config was edited after preparation')
    require(config['url'] in text and config['publishableKey'] in text, 'DEV copy settings mismatch')
    for item in destination.rglob('*'):
        require(not item.is_symlink(), 'Refusing symlink in DEV copy')
        if item.is_file():
            require(not item.name.startswith('.env') and item.suffix.lower() not in ('.sql','.py'), 'Server artifact in DEV public copy')
            if item.suffix.lower() in ('.js','.html','.json','.css','.svg'):
                value = item.read_text(encoding='utf-8')
                require(PROD_ID not in value and 'sb_secret_' not in value, 'Production endpoint or secret found in DEV public copy')
                for key in re.findall(r'eyJ[A-Za-z0-9_\-.]+', value):
                    require(decode_jwt(key).get('role') != 'service_role', 'Server JWT found in DEV public copy')
    return destination


def run_integration(config, api, browser=False):
    # Fail before account creation if baseline/migration/config is not ready.
    settings = api.expect('/rest/v1/site_settings?key=eq.application_open&select=enabled')
    require(settings == [{'enabled': False}], 'Applications must remain closed')
    require(api.expect('/rest/v1/rpc/get_review_participants', 'POST', {'p_date_id': None}) == [], 'Phase 1-1 RPC is not ready')
    run_id = uuid.uuid4().hex[:12]
    checks = []
    api.run_state = {'runId':run_id,'accounts':[],'objects':[],'fixtures':{},'checks':checks}

    def passed(label):
        checks.append(label)
        print('PASS:', label)
        write_status('running',checks)

    sessions = {}
    for kind in ('admin','regular'):
        email = 'phase11-' + kind + '-' + run_id + '@example.com'
        password = 'Aa1!' + secrets.token_urlsafe(36)
        # Auto-confirmed synthetic accounts: no invitation or mail workflow.
        created = api.expect('/auth/v1/admin/users', 'POST', {'email':email,'password':password,'email_confirm':True}, server=True, expected=(200,201))
        user = created.get('user',created)
        require(user.get('id') and user.get('email') == email, 'Synthetic Auth identity mismatch')
        api.run_state['accounts'].append({'id':user['id'],'email':email,'kind':kind})
        api.browser_users[kind] = {'email':email,'password':password}
        if kind == 'admin':
            api.expect('/rest/v1/admin_users', 'POST', {'email':email,'name':'SYNTHETIC ADMIN','is_active':True}, server=True, expected=(201,))
        session = api.expect('/auth/v1/token?grant_type=password', 'POST', {'email':email,'password':password})
        require(session.get('access_token') and session.get('refresh_token'), 'Auth login session incomplete')
        sessions[kind] = session
        result = api.expect('/rest/v1/rpc/is_application_admin', 'POST', {}, token=session['access_token'])
        require(result is (kind == 'admin'), 'Incorrect admin authorization after login')
        refreshed = api.expect('/auth/v1/token?grant_type=refresh_token', 'POST', {'refresh_token':session['refresh_token']})
        require(refreshed.get('access_token') and refreshed.get('refresh_token'), 'Auth refresh session incomplete')
        require(api.expect('/rest/v1/rpc/is_application_admin', 'POST', {}, token=refreshed['access_token']) is (kind == 'admin'), 'Incorrect authorization after refresh')
        sessions[kind] = refreshed
        api.sessions[kind] = refreshed
    passed('real Auth password login + refresh + admin/regular separation')
    admin = sessions['admin']['access_token']
    regular = sessions['regular']['access_token']
    event, inactive = str(uuid.uuid4()), str(uuid.uuid4())
    male, female = str(uuid.uuid4()), str(uuid.uuid4())
    male_participant, female_participant = str(uuid.uuid4()), str(uuid.uuid4())
    api.run_state['fixtures'] = {'events':[event,inactive],'applications':[male,female],
                                 'participants':[male_participant,female_participant],
                                 'reviewEventId':event,'retention':'retain synthetic rows for future development'}
    api.expect('/rest/v1/dates', 'POST', [
        {'id':event,'title':'SYNTHETIC '+run_id,'event_date':'2099-'+run_id,'is_active':True},
        {'id':inactive,'title':'SYNTHETIC INACTIVE '+run_id,'event_date':'2098-'+run_id,'is_active':False},
    ], token=admin, expected=(201,))
    api.expect('/rest/v1/application_submissions', 'POST', [
        {'id':male,'date_id':event,'name':'SYNTHETIC MALE '+run_id,'kakao_id':'SYNTHETIC_CONTACT_M','gender':'남성','program_type':'다대다 로테이션 소개팅','payload':{'synthetic_run':run_id},'selection_status':'selected'},
        {'id':female,'date_id':event,'name':'SYNTHETIC FEMALE '+run_id,'kakao_id':'SYNTHETIC_CONTACT_F','gender':'여성','program_type':'다대다 로테이션 소개팅','payload':{'synthetic_run':run_id},'selection_status':'selected'},
    ], server=True, expected=(201,))
    rows = api.expect('/rest/v1/application_submissions?id=eq.'+male+'&select=id,payment_status', token=admin)
    require(len(rows) == 1, 'Admin application read failed')
    api.expect('/rest/v1/application_submissions?id=eq.'+male, 'PATCH', {'payment_status':'paid'}, token=admin, expected=(204,))
    changed = api.expect('/rest/v1/application_submissions?id=eq.'+male+'&select=payment_status', token=admin)
    require(changed == [{'payment_status':'paid'}], 'Admin status update was not stored')
    api.expect('/rest/v1/dates?id=eq.'+event, 'PATCH', {'title':'SYNTHETIC UPDATED '+run_id}, token=admin, expected=(204,))
    participants = [
        {'id':male_participant,'date_id':event,'submission_id':male,'participant_number':'남자 1번','nickname':'PRIVATE_SYNTHETIC_M'},
        {'id':female_participant,'date_id':event,'submission_id':female,'participant_number':'여자 1번','nickname':'PRIVATE_SYNTHETIC_F'},
    ]
    api.expect('/rest/v1/event_participants?on_conflict=date_id,submission_id', 'POST', participants, token=admin,
               headers={'Prefer':'resolution=merge-duplicates'}, expected=(200,201))
    # Existing UI upsert sends only these three fields.
    api.expect('/rest/v1/event_participants?on_conflict=date_id,submission_id', 'POST',
               {'date_id':event,'submission_id':male,'attendance_status':'pending'}, token=admin,
               headers={'Prefer':'resolution=merge-duplicates'}, expected=(200,201))
    passed('admin application SELECT/PATCH and event/participant management')
    for token in (None, regular):
        visible = api.expect('/rest/v1/rpc/get_review_participants', 'POST', {'p_date_id':event}, token=token)
        require(len(visible) == 2 and all(set(row) == {'id','participant_number','gender'} for row in visible), 'Public RPC privacy contract failed')
        require(api.expect('/rest/v1/rpc/get_review_participants', 'POST', {'p_date_id':inactive}, token=token) == [], 'Inactive event was exposed')
        status, data = api.request('/rest/v1/event_participant_public?id=eq.'+male_participant+'&select=name,kakao_id', token=token)
        require(status in (401,403) or (status == 200 and data == []), 'Private View exposed data')
        status, data = api.request('/rest/v1/application_submissions?id=eq.'+male+'&select=name,kakao_id', token=token)
        require(status in (401,403) or (status == 200 and data == []), 'Private applications exposed data')
        api.expect('/rest/v1/application_submissions', 'POST', {'payload':{},'name':'SYNTHETIC CLOSED'}, token=token, expected=(401,403))
        for column,value in [('payment_status','paid'),('selection_status','selected'),('matching_status','matched'),('admin_note','FORGED')]:
            api.expect('/rest/v1/application_submissions','POST',{'payload':{},column:value},token=token,expected=(401,403))
    require(api.expect('/rest/v1/application_submissions?id=eq.'+male,'PATCH',{'payment_status':'waived'},token=regular,
                       headers={'Prefer':'return=representation'}) == [], 'Regular user modified admin state')
    passed('public RPC minimum fields, private data denial and closed applications')
    review_id = str(uuid.uuid4())
    # Public review input has no id/created_at/private snapshot columns.
    review = api.expect('/rest/v1/review_submissions','POST',{
        'date_id':event,'event_date':'2099-'+run_id,'reviewer_name':'SELF_REPORTED_SYNTHETIC',
        'invite_kakao_id':'SYNTHETIC_SELF_CONTACT','participant_number':'남자 1번',
        'participant_gender':'남성','reviewer_participant_id':male_participant,
        'first_choice':'여자 1번','first_choice_participant_id':female_participant,
        'operation_consent':True,'contact_share_consent':True,'one_way_private_confirmed':True,
        'payload':{'synthetic_run':run_id,'test_marker':review_id},
    },expected=(201,))
    require(len(api.expect('/rest/v1/review_submissions?date_id=eq.'+event+'&select=id',token=admin)) == 1, 'Admin review read failed')
    passed('anonymous review INSERT + admin review SELECT compatibility')
    # Harmless synthetic 1x1 PNG. No production object paths/images are read.
    png = base64.b64decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=')
    object_path = 'phase1-1/' + run_id + '/synthetic.png'
    api.expect('/storage/v1/object/application-files/'+object_path,'POST',png,token=admin,
               headers={'Content-Type':'image/png','x-upsert':'false'},expected=(200,201))
    api.run_state['objects'].append({'bucket':'application-files','path':object_path})
    actual = api.expect('/storage/v1/object/authenticated/application-files/'+object_path,token=admin,raw=True)
    require(actual == png, 'Admin file download differs from synthetic image')
    listed = api.expect('/storage/v1/object/list/application-files','POST',{'prefix':'phase1-1/'+run_id},token=admin)
    require(any(row.get('name') == 'synthetic.png' for row in listed), 'Admin Storage list failed')
    signed = api.expect('/storage/v1/object/sign/application-files/'+object_path,'POST',{'expiresIn':60},token=admin)
    signed_path = signed.get('signedURL') or signed.get('signedUrl')
    require(isinstance(signed_path,str), 'Storage did not return signed URL')
    if signed_path.startswith('/object/'):
        signed_path = '/storage/v1' + signed_path
    require(api.expect(signed_path,raw=True) == png, 'Signed file access failed')
    for token in (None,regular):
        status,_ = api.request('/storage/v1/object/authenticated/application-files/'+object_path,token=token,raw=True)
        require(status in (400,401,403,404), 'Non-admin downloaded private file')
        api.expect('/storage/v1/object/application-files/phase1-1/'+run_id+'/denied-'+('anon' if token is None else 'regular')+'.png',
                   'POST',png,token=token,headers={'Content-Type':'image/png'},expected=(400,401,403))
        status,data = api.request('/storage/v1/object/list/application-files','POST',{'prefix':'phase1-1/'+run_id},token=token)
        require(status in (400,401,403) or (status == 200 and data == []), 'Non-admin listed private files')
        status,data = api.request('/storage/v1/object/sign/application-files/'+object_path,'POST',{'expiresIn':60},token=token)
        require(status in (400,401,403,404) and not (isinstance(data,dict) and (data.get('signedURL') or data.get('signedUrl'))), 'Non-admin minted a signed URL')
    passed('real Storage upload/list/download, signed URL and non-admin denial')
    if browser:
        verify_public(config)
        runtime_path=CACHE / 'browser-runtime.json'
        runtime=json.loads(runtime_path.read_text(encoding='utf-8')) if runtime_path.exists() else {}
        node = os.environ.get('YOUTH_CAMPUS_NODE') or shutil.which('node') or runtime.get('nodeExecutable')
        require(bool(node), 'Local Node executable is required for browser integration')
        payload = {'projectId':DEV_ID,'runId':run_id,'eventId':event,'dateText':'2099-'+run_id,
                   'applicationId':male,'objectPath':object_path,'imageBytes':len(png),
                   'admin':api.browser_users['admin'],'regular':api.browser_users['regular']}
        allowed_env={'SYSTEMROOT','WINDIR','TEMP','TMP','PATH','USERPROFILE','LOCALAPPDATA','APPDATA',
                     'PROGRAMFILES','PROGRAMFILES(X86)','COMSPEC','PATHEXT','ALLUSERSPROFILE'}
        browser_env={key:value for key,value in os.environ.items() if key.upper() in allowed_env}
        browser_env['PLAYWRIGHT_CORE_PATH']=os.environ.get('PLAYWRIGHT_CORE_PATH') or runtime.get('playwrightCorePath','playwright-core')
        browser_env['BROWSER_EXECUTABLE']=os.environ.get('BROWSER_EXECUTABLE') or runtime.get('browserExecutable','')
        process = subprocess.run([node,str(Path(__file__).with_name('browser-integration.cjs'))],
                                 input=json.dumps(payload),capture_output=True,text=True,encoding='utf-8',
                                 timeout=240,env=browser_env,creationflags=getattr(subprocess,'CREATE_NO_WINDOW',0))
        result = json.loads(process.stdout) if process.stdout.strip() else {}
        for label in result.get('checks',[]):
            passed(label)
        require(process.returncode == 0, process.stderr.strip() if process.stderr.startswith('STOP: DEV browser') else 'DEV browser integration failed; sensitive diagnostics suppressed')
        require(result.get('passed') is True and result.get('blockedProduction') == 0, 'Browser isolation contract failed')
    require(api.expect('/rest/v1/site_settings?key=eq.application_open&select=enabled') == [{'enabled':False}], 'Application closure changed')
    return {'projectId':DEV_ID,'runId':run_id,'finishedAt':datetime.now(timezone.utc).isoformat(),
            'checks':checks,'syntheticOnly':True,'applicationOpen':False,'passed':True,
            'retainedFixtures':api.run_state['fixtures']}


def cleanup_transient(api):
    state = api.run_state
    if not state:
        return {'accountsDeleted':0,'filesDeleted':0,'allowlistRowsDeleted':0}
    summary = {'accountsDeleted':0,'filesDeleted':0,'allowlistRowsDeleted':0}
    for obj in state['objects']:
        require(obj['bucket']=='application-files' and obj['path'].startswith('phase1-1/'+state['runId']+'/')
                and '..' not in obj['path'], 'Refusing cleanup outside this synthetic run')
        api.expect('/storage/v1/object/application-files','DELETE',{'prefixes':[obj['path']]},server=True,expected=(200,204))
        status,_ = api.request('/storage/v1/object/authenticated/application-files/'+obj['path'],server=True,raw=True)
        require(status in (400,404), 'Synthetic file cleanup not confirmed')
        summary['filesDeleted'] += 1
    for session in api.sessions.values():
        api.expect('/auth/v1/logout?scope=global','POST',token=session['access_token'],expected=(200,204,401,403))
    for account in state['accounts']:
        require(account['email']=='phase11-'+account['kind']+'-'+state['runId']+'@example.com', 'Cleanup account tag mismatch')
        user = api.expect('/auth/v1/admin/users/'+account['id'],server=True)
        user = user.get('user',user)
        require(user.get('id')==account['id'] and user.get('email')==account['email'], 'Cleanup Auth identity mismatch')
        if account['kind']=='admin':
            path='/rest/v1/admin_users?email=eq.'+urllib.parse.quote(account['email'],safe='')
            api.expect(path,'DELETE',server=True,expected=(204,))
            require(api.expect(path+'&select=email',server=True)==[], 'Synthetic admin allowlist cleanup failed')
            summary['allowlistRowsDeleted'] += 1
        api.expect('/auth/v1/admin/users/'+account['id'],'DELETE',server=True,expected=(200,204))
        status,_ = api.request('/auth/v1/admin/users/'+account['id'],server=True)
        require(status in (404,422), 'Synthetic Auth cleanup not confirmed')
        summary['accountsDeleted'] += 1
    api.browser_users.clear()
    api.sessions.clear()
    return summary


def write_result(result):
    run_id=result['runId']
    output = CACHE / 'results' / (run_id + '.json')
    output.parent.mkdir(parents=True,exist_ok=True)
    output.write_text(json.dumps(result,indent=2)+'\n',encoding='utf-8')
    print('Sanitized DEV result:', output.relative_to(ROOT))


class QuietHandler(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *_args):
        pass


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--project-id',required=True)
    parser.add_argument('command',choices=['prepare-public','serve','integration'])
    parser.add_argument('--allow-dev-writes',action='store_true',help='Only after explicit user approval; not a substitute for approval')
    parser.add_argument('--browser',action='store_true',help='Real local browser + DEV API; credentials on subprocess stdin only')
    parser.add_argument('--cleanup-transient',action='store_true',help='After approval, remove only accounts/files created by this run')
    args = parser.parse_args(argv)
    config = load_environment(args.project_id)
    if args.command == 'prepare-public':
        print('Prepared local DEV copy:', prepare_public(config).relative_to(ROOT))
    elif args.command == 'serve':
        directory = verify_public(config)
        handler = functools.partial(QuietHandler,directory=str(directory))
        with http.server.ThreadingHTTPServer(('127.0.0.1',config['localPort']),handler) as server:
            print('DEV public only: http://127.0.0.1:'+str(config['localPort'])+'/')
            server.serve_forever()
    else:
        require(args.allow_dev_writes, 'Remote writes are disabled; obtain user approval first')
        write_status('starting')
        key = os.environ.get('YOUTH_CAMPUS_DEV_SECRET_KEY')
        if not key and sys.stdin.isatty():
            key = getpass.getpass('DEV secret key (local input, hidden; never paste in chat): ')
        api=DevApi(config,validate_secret(key))
        result=None
        failure=None
        try:
            result=run_integration(config,api,browser=args.browser)
        except (RuntimeError,subprocess.TimeoutExpired) as error:
            failure=str(error) if isinstance(error,RuntimeError) else 'DEV browser timed out; diagnostics suppressed'
        finally:
            cleanup=None
            if args.cleanup_transient:
                try:
                    cleanup=cleanup_transient(api)
                except RuntimeError:
                    failure=(failure+'; ' if failure else '')+'Transient cleanup incomplete; inspect only this synthetic run'
            if api.run_state:
                result=result or {'projectId':DEV_ID,'runId':api.run_state['runId'],'passed':False,
                                  'checks':api.run_state['checks'],'retainedFixtures':api.run_state['fixtures']}
                result['cleanup']=cleanup
                if failure:
                    result['passed']=False
                    result['failure']=failure
                write_result(result)
        if failure:
            raise RuntimeError(failure)
        write_status('passed',result['checks'])
        print('DEV integration passed; transient cleanup:', 'completed' if args.cleanup_transient else 'not requested')


if __name__ == '__main__':
    try:
        main()
    except (RuntimeError,FileNotFoundError,json.JSONDecodeError) as error:
        write_status('stopped: '+str(error))
        print('STOP:',str(error),file=sys.stderr)
        sys.exit(1)
