// Real DEV SDK/Auth/REST/Storage. Credentials arrive only on stdin, never argv.
const assert = require('node:assert/strict');
const { createHash } = require('node:crypto');
const fs = require('node:fs');
const http = require('node:http');
const path = require('node:path');
const { chromium } = require(process.env.PLAYWRIGHT_CORE_PATH || 'playwright-core');
const DEV = 'byxpuzwamddaemzdquwu';
const API = `https://${DEV}.supabase.co`;
const workspace = path.resolve(__dirname, '../..');
const root = path.join(workspace, '.cache/youth-campus-dev/public');
let stage = 'read-memory-input';
const checks = [];

(async () => {
  let input = '';
  for await (const part of process.stdin) input += part;
  const fixture = JSON.parse(input);
  input = '';
  assert.equal(fixture.projectId, DEV);
  assert.equal(Object.hasOwn(fixture, 'secret'), false);
  const sdk = fs.readFileSync(path.join(workspace, '.cache/youth-campus-dev/vendor/supabase.min.js'), 'utf8');
  assert.equal(createHash('sha256').update(sdk).digest('hex'),'8c186ccd56334231c9132b3f299aff6d4cead2165ab5c0cfe81a812cff7a4ef4');
  const server = http.createServer((req, res) => {
    const pathname = decodeURIComponent(new URL(req.url, 'http://localhost').pathname);
    const file = path.resolve(root, '.' + (pathname === '/' ? '/index.html' : pathname));
    if (!file.startsWith(root + path.sep)) { res.writeHead(403).end(); return; }
    try {
      res.setHeader('Content-Type', ({'.html':'text/html','.js':'text/javascript','.css':'text/css','.svg':'image/svg+xml'})[path.extname(file)] || 'application/octet-stream');
      res.end(fs.readFileSync(file));
    } catch { res.writeHead(404).end(); }
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  const origin = 'http://127.0.0.1:' + server.address().port;
  let browser;
  let blockedProduction = 0;
  const errors = [];
  try {
    stage = 'launch-browser';
    browser = await chromium.launch({headless:true,executablePath:process.env.BROWSER_EXECUTABLE,timeout:20000});
    async function context() {
      const c = await browser.newContext();
      await c.route('**/*', route => {
        const url = route.request().url();
        if (url.startsWith(origin + '/') || new URL(url).origin === API) return route.continue();
        if (url.includes('@supabase/supabase-js@2')) return route.fulfill({contentType:'text/javascript',body:sdk});
        if (url.includes('.supabase.co')) { blockedProduction++; return route.abort(); }
        return route.fulfill({status:200,body:''}); // Fonts only; no mocked API.
      });
      c.on('page', page => { page.on('pageerror', () => errors.push(stage)); page.setDefaultTimeout(20000); });
      return c;
    }
    const anon = await context();
    const publicPage = await anon.newPage();
    stage = 'closed-application';
    await publicPage.goto(origin + '/#application-form');
    await publicPage.locator('#application-form .application-complete').waitFor();
    assert.equal(await publicPage.locator('[data-link-id=application]').getAttribute('aria-disabled'),'true');
    checks.push('real-homepage-closed-application');

    stage = 'anonymous-review-submit';
    await publicPage.goto(origin + '/review.html');
    await publicPage.locator('[data-field=event_date] select option[value="'+fixture.dateText+'"]').waitFor({state:'attached'});
    await publicPage.locator('[data-field=event_date] select').selectOption(fixture.dateText);
    await publicPage.locator('[data-field=name] input').fill('SYNTHETIC FEMALE BROWSER ' + fixture.runId);
    await publicPage.locator('[data-field=invite_kakao_id] input').fill('SYNTHETIC_BROWSER_CONTACT');
    await publicPage.locator('[data-field=participant_gender] input[value="여성"]').check();
    await publicPage.locator('[data-field=participant_number] input').fill('여자 1번');
    await publicPage.locator('[data-field=has_after_interest] input[value="있었다"]').check();
    stage = 'anonymous-review-participant-choice';
    await publicPage.locator('[data-field=first_choice] select').selectOption('남자 1번');
    const labels = await publicPage.locator('[data-field=first_choice] option').allTextContents();
    assert.ok(labels.includes('남자 1번') && !labels.some(s => s.includes('PRIVATE_SYNTHETIC')));
    const fields = await publicPage.evaluate(() => window.CheongchunCampus.config.reviewForm.fields.map(f => ({name:f.name,type:f.type,required:!!f.required})));
    for (const field of fields.filter(f => f.required)) {
      const wrapper = publicPage.locator('[data-field="'+field.name+'"]');
      if (!await wrapper.count() || !await wrapper.isVisible()) continue;
      if (field.type === 'choice' && !await wrapper.locator('input:checked').count()) await wrapper.locator('input').first().check();
      else if (field.type === 'checkbox') await wrapper.locator('input').check();
      else if (field.type === 'select') {
        const control = wrapper.locator('select');
        if (!await control.inputValue()) {
          const value = await control.locator('option').evaluateAll(options => options.find(option => option.value && !option.disabled)?.value);
          assert.ok(value);
          await control.selectOption(value);
        }
      }
      else if (['text','textarea'].includes(field.type)) {
        const control = wrapper.locator('input,textarea');
        if (!await control.inputValue()) await control.fill('SYNTHETIC BROWSER');
      }
    }
    stage = 'anonymous-review-submit-required-fields';
    await publicPage.locator('.application-next').click();
    assert.equal(await publicPage.locator('.application-field.is-invalid').count(),0);
    await publicPage.getByText('후기 제출이 완료되었습니다.',{exact:true}).waitFor();
    checks.push('real-anonymous-review-ui-submit');
    await anon.close();

    stage = 'regular-user-ui-denial';
    const regularContext = await context();
    const regular = await regularContext.newPage();
    await regular.goto(origin + '/admin.html');
    await regular.locator('#login-email').fill(fixture.regular.email);
    await regular.locator('#login-password').fill(fixture.regular.password);
    await regular.locator('#login-form button[type=submit]').click();
    await regular.waitForFunction(() => document.querySelector('#login-message').textContent.includes('관리자 권한'));
    assert.equal(await regular.locator('#admin-panel').isVisible(),false);
    checks.push('real-regular-login-admin-ui-denial');
    await regularContext.close();

    stage = 'admin-ui-login';
    const adminContext = await context();
    const admin = await adminContext.newPage();
    await admin.goto(origin + '/admin.html');
    await admin.locator('#login-email').fill(fixture.admin.email);
    await admin.locator('#login-password').fill(fixture.admin.password);
    await admin.locator('#login-form button[type=submit]').click();
    await admin.locator('#admin-panel').waitFor({state:'visible'});
    checks.push('real-admin-ui-login');
    stage = 'admin-ui-select-synthetic-row';
    // Existing UI defaults to pending applications; this fixture is selected.
    await admin.locator('#selection-filter').selectOption('selected');
    await admin.getByText('SYNTHETIC MALE ' + fixture.runId,{exact:true}).first().click();
    stage = 'admin-ui-set-payment';
    await admin.locator('#payment-status').selectOption('deposit_paid');
    stage = 'admin-ui-save-and-participant-upsert';
    const upsertResponse = admin.waitForResponse(r => r.url().startsWith(API+'/rest/v1/event_participants') && r.request().method() === 'POST');
    await admin.locator('#review-form button[type=submit]').click();
    assert.ok((await upsertResponse).ok());
    stage = 'admin-ui-confirm-stored-status';
    const status = await admin.evaluate(async id => {
      const client = window.CheongchunCampus.services.getSupabaseClient();
      const {data,error} = await client.from('application_submissions').select('payment_status').eq('id',id).single();
      return !error && data.payment_status === 'deposit_paid';
    },fixture.applicationId);
    assert.equal(status,true);
    checks.push('real-admin-ui-status-save-and-participant-upsert');

    stage = 'browser-refresh-storage';
    const storage = await admin.evaluate(async f => {
      const client = window.CheongchunCampus.services.getSupabaseClient();
      const refreshed = await client.auth.refreshSession();
      if (refreshed.error) return false;
      const permission = await client.rpc('is_application_admin');
      if (permission.error || permission.data !== true) return false;
      const file = await client.storage.from('application-files').download(f.path);
      const signed = await client.storage.from('application-files').createSignedUrl(f.path,60);
      if (file.error || signed.error || file.data.size !== f.bytes) return false;
      const url = new URL(signed.data.signedUrl);
      if (url.origin !== f.origin) return false;
      const response = await fetch(url.href);
      return response.ok && (await response.arrayBuffer()).byteLength === f.bytes;
    },{path:fixture.objectPath,bytes:fixture.imageBytes,origin:API});
    assert.equal(storage,true);
    checks.push('real-browser-jwt-refresh-and-storage-sdk');

    stage = 'admin-review-matching';
    await admin.goto(origin + '/review-admin.html');
    await admin.locator('#admin-panel').waitFor({state:'visible'});
    await admin.locator('#date-filter option[value="'+fixture.dateText+'"]').waitFor({state:'attached'});
    await admin.locator('#date-filter').selectOption(fixture.dateText);
    await admin.waitForFunction(() => document.querySelector('#total-count').textContent === '2');
    assert.equal(await admin.locator('#mutual-count').textContent(),'1');
    assert.ok((await admin.locator('#mutual-list').innerText()).includes('남자 1번'));
    await admin.setViewportSize({width:420,height:900});
    assert.equal(await admin.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1),true);
    await admin.locator('#logout-button').click();
    await admin.locator('#login-panel').waitFor({state:'visible'});
    checks.push('real-admin-review-mutual-match-and-logout');
    await adminContext.close();
    assert.equal(blockedProduction,0);
    assert.deepEqual(errors,[]);
    process.stdout.write(JSON.stringify({passed:true,checks,blockedProduction,runtimeErrors:errors.length})+'\n');
  } finally {
    fixture.admin.password = ''; fixture.regular.password = '';
    if (browser) await browser.close();
    await new Promise(resolve => server.close(resolve));
  }
})().catch(error => {
  process.stdout.write(JSON.stringify({passed:false,checks,stage,errorKind:error.name})+'\n');
  process.stderr.write('STOP: DEV browser integration failed at '+stage+' ('+error.name+'); sensitive diagnostics suppressed\n');
  process.exitCode=1;
});
