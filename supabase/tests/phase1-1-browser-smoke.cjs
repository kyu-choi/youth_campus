// Optional local smoke test using an already installed playwright-core/Chrome.
// Set PLAYWRIGHT_CORE_PATH and BROWSER_EXECUTABLE if not on the module search path.
// All external requests are intercepted. No production API or data is accessed.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const http = require('node:http');
const path = require('node:path');
const { chromium } = require(process.env.PLAYWRIGHT_CORE_PATH || 'playwright-core');
const root = path.resolve(__dirname, '../../public');
const mockSdk = `
window.__calls = [];
window.supabase = { createClient() { return {
 auth: {
  getSession: async () => ({data:{session: window.__admin ? {user:{email:'admin@example.invalid'}} : null}}),
  signInWithPassword: async () => {window.__admin=true; return {error:null};},
  signOut: async () => {window.__admin=false; return {error:null};}
 },
 rpc: async (name,args) => {
  window.__calls.push({rpc:name,args});
  return {data: name==='is_application_admin' ? !!window.__admin : [
   {id:'self',participant_number:'남자 1번',gender:'남성'},
   {id:'choice',participant_number:'여자 1번',gender:'여성'}], error:null};
 },
 from(table) {
  let write=false;
  const q={};
  for(const method of ['select','eq','order','limit','in','insert','update','upsert']) q[method]=(...args)=>{
   if(['insert','update','upsert'].includes(method)) { write=true;window.__calls.push({table,method,args}); }
   return q;
  };
  const result=()=>({data: write?null:table==='site_settings'?{enabled:false}:table==='review_event_dates'?
   [{id:'event',event_date:'2099-01-01',title:'Synthetic event',display_order:0}]:[],error:null});
  q.maybeSingle=async()=>result();q.single=q.maybeSingle;
  q.then=(resolve,reject)=>Promise.resolve(result()).then(resolve,reject);
  return q;
 }
};} };
`;

(async () => {
  const served = new Map();
  const server = http.createServer((req, res) => {
    const pathname = decodeURIComponent(new URL(req.url, 'http://localhost').pathname);
    const file = path.resolve(root, '.' + (pathname === '/' ? '/index.html' : pathname));
    if (!file.startsWith(root + path.sep)) { res.writeHead(403).end(); return; }
    try {
      const body = fs.readFileSync(file);
      const mime = { '.html':'text/html', '.js':'text/javascript', '.css':'text/css', '.svg':'image/svg+xml' };
      res.setHeader('Content-Type', mime[path.extname(file)] || 'application/octet-stream');
      served.set(pathname, 200);res.end(body);
    } catch { served.set(pathname, 404);res.writeHead(404).end(); }
  });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const base = 'http://127.0.0.1:' + server.address().port;
  let browser;
  try {
    console.log('Launching isolated browser');
    browser = await chromium.launch({ headless: true, executablePath: process.env.BROWSER_EXECUTABLE, timeout:15000 });
    const context = await browser.newContext();
    await context.route('**/*', (route) => {
      const url = route.request().url();
      if (url.startsWith(base)) return route.continue();
      if (url.includes('@supabase/supabase-js')) return route.fulfill({contentType:'text/javascript',body:mockSdk});
      return route.fulfill({status:200,body:''});
    });
    const page = await context.newPage();
    page.setDefaultTimeout(10000);
    page.setDefaultNavigationTimeout(10000);
    const errors = [];
    page.on('pageerror', (e) => errors.push(e.message));
    for (const width of [360,420,768,1440]) {
      console.log(`Checking viewport ${width}`);
      await page.setViewportSize({width,height:900});
      for (const entry of ['/', '/review.html', '/admin.html', '/review-admin.html']) {
        const response = await page.goto(base + entry);
        assert.equal(response.status(),200);
        await page.waitForLoadState('networkidle');
        assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1),true,`${entry} overflow at ${width}`);
        if (entry.includes('admin')) {
          assert.equal(await page.locator('#login-panel').isVisible(),true);
          await page.locator('#login-email').focus();
          await page.keyboard.press('Tab');
          assert.equal(await page.locator('#login-password').evaluate(el => el === document.activeElement),true);
        }
      }
    }
    await page.goto(base + '/#application-form');
    await page.locator('#application-form .application-complete').waitFor();
    assert.equal(await page.locator('[data-link-id=application]').getAttribute('aria-disabled'),'true');
    assert.match(await page.locator('#application-form').innerText(),/신청/);
    assert.equal(await page.locator('#application-form input[type=file]').count(),0);
    await page.goto(base + '/review.html');
    await page.locator('[data-field=event_date] select').selectOption('2099-01-01');
    await page.locator('[data-field=participant_gender] input[value="남성"]').check();
    await page.locator('[data-field=participant_number] input').fill('남자 1번');
    await page.locator('[data-field=has_after_interest] input').first().check();
    const choices = page.locator('[data-field=first_choice] select');
    await choices.waitFor();
    assert.equal(await choices.locator('option').last().textContent(),'여자 1번');
    assert.equal(await page.evaluate(() => window.__calls.some(c=>c.rpc==='get_review_participants')),true);
    // Verify authenticated admin rendering independently of live login/data.
    for (const entry of ['/admin.html','/review-admin.html']) {
      await page.goto(base + entry);
      await page.locator('#login-email').fill('admin@example.invalid');
      await page.locator('#login-password').fill('synthetic-password');
      await page.locator('#login-form button[type=submit]').click();
      await page.locator('#admin-panel').waitFor({state:'visible'});
      await page.locator('#logout-button').click();
      await page.locator('#login-panel').waitFor({state:'visible'});
    }
    assert.deepEqual(errors,[]);
    assert.equal([...served.values()].every(s=>s===200),true);
    console.log(`Browser smoke passed: 4 entries × 4 viewports; ${served.size} local resources; direct closed hash, private-free choices, keyboard login and mocked admin login/logout.`);
  } finally {
    if (browser) await browser.close();
    await new Promise(resolve => server.close(resolve));
  }
})().catch(error => { console.error(error.message);process.exitCode=1; });
