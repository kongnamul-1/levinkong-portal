// Browser test for the client page, using the in-page demo backend.
// Run:  (cd clients && python3 -m http.server 8765) &  node clients/tests/client_page.test.js
// Optional: SHOTS=/some/dir to save screenshots.
const { chromium, devices } = require('playwright');
const BASE = process.env.BASE || 'http://localhost:8765/';
const SHOTS = process.env.SHOTS;
let failures = 0;
const check = (ok, label, detail) => { console.log((ok ? 'PASS ' : 'FAIL ') + label + (ok ? '' : '  -> ' + (detail || ''))); if (!ok) failures++; };

async function noHScroll(page) { return page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1); }

(async () => {
  const browser = await chromium.launch();

  // ---------------- real mode: sign-in screen only, no network to Supabase ----------------
  {
    const ctx = await browser.newContext();
    const page = await ctx.newPage();
    const errors = [], supabaseCalls = [];
    page.on('pageerror', (e) => errors.push(String(e)));
    page.on('console', (m) => { if (m.type() === 'error' && !/fonts\.g/.test(m.text())) errors.push(m.text()); });
    await page.route('**/*.supabase.co/**', (r) => { supabaseCalls.push(r.request().url()); r.abort(); });
    await page.goto(BASE);
    await page.waitForSelector('#siForm');
    check(true, 'Real mode shows the sign-in form');
    check(await page.evaluate(() => typeof window.supabase?.createClient === 'function'), 'Bundled Supabase library loads');
    check(await page.isHidden('#demoFlag'), 'Real mode has no demo banner');
    await page.fill('#email', 'not-an-email');
    await page.click('#siBtn');
    check(await page.isVisible('#siMsg'), 'Invalid email is rejected before sending');
    check(supabaseCalls.length === 0, 'Nothing is sent to Supabase before a valid sign-in', supabaseCalls.join(', '));
    check(errors.length === 0, 'Real mode: no script errors', errors.join(' | '));
    await ctx.close();
  }

  // ---------------- demo mode: full client journey (desktop) ----------------
  const ctx = await browser.newContext({ viewport: { width: 1280, height: 900 }, deviceScaleFactor: SHOTS ? 2 : 1 });
  const page = await ctx.newPage();
  const errors = [];
  page.on('pageerror', (e) => errors.push(String(e)));
  page.on('console', (m) => { if (m.type() === 'error' && !/fonts\.g/.test(m.text())) errors.push(m.text()); });
  await page.route('**/*.supabase.co/**', (r) => r.abort());
  page.on('dialog', (d) => d.accept());

  await page.goto(BASE + '?demo');
  await page.waitForSelector('#siForm');
  if (SHOTS) await page.screenshot({ path: SHOTS + '/1-sign-in.png' });
  await page.fill('#email', 'alex.client@example.com');
  await page.click('#siBtn');
  await page.waitForSelector('text=Check your email');
  const otp = await page.evaluate(() => window.LK_DEMO_LOG.find((x) => x[0] === 'otp'));
  check(otp && otp[2].shouldCreateUser === false, 'Sign-in never creates new accounts (shouldCreateUser: false)');
  await page.waitForSelector('.hero', { timeout: 5000 });
  check(true, 'Signed in and the deal page loads');

  const heroText = await page.textContent('.hero');
  check(heroText.includes('123 Third Avenue') && heroText.includes('Unit 14B'), 'Shows address and unit');
  check(heroText.includes('3 of 8 documents received'), 'Progress counts received items', heroText);
  check(/12 days left/.test(heroText), 'Shows days until the due date', heroText);
  check(await page.getAttribute('.bar', 'aria-valuenow') === '38', 'Progress bar at 38%');
  check(await page.textContent('.steps [aria-current="step"]') === 'Collecting documents', 'Current stage highlighted');
  check((await page.$$('section[aria-labelledby="openTitle"] > article.item[data-item]')).length === 5, '5 open items listed');
  const chip = (id) => page.textContent(`[data-item="${id}"] .chip`);
  check(await chip('r5') === 'Sent, awaiting review', 'Item with an unfiled upload shows "Sent, awaiting review"');
  check(await chip('r3') === 'Needed', 'Missing item shows "Needed"');
  check(await chip('r4') === 'In review', 'Pending item shows "In review"');
  check((await page.textContent('[data-item="r8"]')).includes('Please send a signed copy'), 'Returned file shows the team\'s note');
  check(await page.$('[data-item="r5"] [data-withdraw]') !== null, 'Unfiled upload can be removed');
  check((await page.textContent('.agent')).includes('agent@example.com'), 'Agent contact shown');
  check((await page.textContent('.fees')).includes('$650'), 'Building fees shown');
  if (SHOTS) await page.screenshot({ path: SHOTS + '/2-deal-desktop.png', fullPage: true });

  // Upload a file to "Federal tax returns"
  await page.setInputFiles('[data-item="r3"] input[type=file]', { name: '2024 Tax Return.pdf', mimeType: 'application/pdf', buffer: Buffer.from('%PDF-1.4 demo') });
  await page.waitForFunction(() => document.querySelector('[data-item="r3"] .files')?.textContent.includes('2024 Tax Return.pdf'), null, { timeout: 5000 });
  check(true, 'Uploaded file appears under its item');
  check(await chip('r3') === 'Sent, awaiting review', 'Item switches to "Sent, awaiting review" after upload');
  const log = await page.evaluate(() => window.LK_DEMO_LOG);
  const up = log.find((x) => x[0] === 'upload');
  check(up && /^client-uploads\/deal_demo1\/00000000-demo-4000-8000-0000000000a1\/\d+-[a-z0-9]+-2024_Tax_Return\.pdf$/.test(up[2]), 'File stored in the client\'s own folder with a safe name', up && up[2]);
  check(up && up[3] === 'application/pdf', 'Content type sent with the file');
  const ins = log.find((x) => x[0] === 'insert');
  check(ins && ins[2].item_id === 'r3' && ins[2].file_name === '2024 Tax Return.pdf' && !('status' in ins[2]) && !('uploaded_by' in ins[2]), 'Upload record links to the item and lets the database set owner and status', JSON.stringify(ins));

  // Rejected file type and empty file
  const before = (await page.evaluate(() => window.LK_DEMO_LOG)).length;
  await page.setInputFiles('[data-item="r2"] input[type=file]', { name: 'setup.exe', mimeType: 'application/octet-stream', buffer: Buffer.from('MZ') });
  await page.waitForSelector('#toast:not(.hidden)');
  check((await page.textContent('#toast')).includes('isn’t a supported file type'), 'Unsupported file type is refused with a message');
  check((await page.evaluate(() => window.LK_DEMO_LOG)).length === before, 'Refused file is never uploaded');

  // "Anything else" upload
  await page.setInputFiles('input[data-input=""]', { name: 'pet letter.jpg', mimeType: 'image/jpeg', buffer: Buffer.from('jpg') });
  await page.waitForFunction(() => [...document.querySelectorAll('.files')].some((u) => u.textContent.includes('pet letter.jpg')), null, { timeout: 5000 });
  check(true, '"Send another document" upload works');

  // Withdraw the unfiled bank statement
  await page.click('[data-item="r5"] [data-withdraw]');
  await page.waitForFunction(() => !document.querySelector('[data-item="r5"] .files'), null, { timeout: 5000 });
  check(await chip('r5') === 'Needed', 'Removing an unfiled upload works and the item goes back to "Needed"');
  check(await page.$('[data-item="r7"] [data-withdraw]') === null, 'Filed uploads cannot be removed');

  // Received section
  await page.click('details.done-list summary');
  check((await page.textContent('details.done-list')).includes('Employment verification letter'), 'Received items listed in their own section');

  // Switch deal
  await page.click('[data-deal="deal_demo2"]');
  await page.waitForFunction(() => document.querySelector('.hero h1')?.textContent.includes('565 Broome'));
  check((await page.textContent('#openTitle')) === 'All documents received', 'Second deal: all received message');
  check((await page.textContent('.steps [aria-current="step"]')) === 'Submitted to the building', 'Second deal shows its stage');
  check(await noHScroll(page), 'Desktop: no sideways scrolling');

  // Sign out
  await page.click('#signOut');
  await page.waitForSelector('#siForm');
  check(true, 'Sign out returns to the sign-in screen');
  check(errors.length === 0, 'Demo mode: no script errors', errors.join(' | '));
  await ctx.close();

  // ---------------- phone ----------------
  const phone = await browser.newContext({ ...devices['iPhone 13'] });
  const p = await phone.newPage();
  await p.route('**/*.supabase.co/**', (r) => r.abort());
  await p.goto(BASE + '?demo');
  await p.fill('#email', 'alex.client@example.com');
  await p.click('#siBtn');
  await p.waitForSelector('.hero', { timeout: 5000 });
  check(await noHScroll(p), 'Phone: no sideways scrolling');
  if (SHOTS) await p.screenshot({ path: SHOTS + '/3-deal-phone.png', fullPage: true });
  await phone.close();

  await browser.close();
  console.log(failures ? `\n${failures} FAILED` : '\nALL CLIENT PAGE TESTS PASSED');
  process.exit(failures ? 1 : 0);
})().catch((e) => { console.error(e); process.exit(1); });
