// Browser test for the team portal on its demo backend.
// Run:  (cd team && python3 -m http.server 8766) &  node team/tests/team_portal.test.js
const { chromium } = require('playwright');
const fs = require('fs');
const BASE = process.env.BASE || 'http://localhost:8766/';
const SHOTS = process.env.SHOTS;
let failures = 0;
const check = (ok, label, detail) => { console.log((ok ? 'PASS ' : 'FAIL ') + label + (ok ? '' : '  -> ' + (detail || ''))); if (!ok) failures++; };

async function tinyPdf(page, text) {
  return Buffer.from(await page.evaluate(async (t) => {
    const d = await window.PDFLib.PDFDocument.create();
    const pg = d.addPage([612, 792]);
    t.split('\n').forEach((line, i) => pg.drawText(line, { x: 50, y: 720 - i * 18, size: 11 }));
    return Array.from(await d.save());
  }, text));
}

(async () => {
  const browser = await chromium.launch();

  // ---------- real mode: sign-in only, nothing sent ----------
  {
    const page = await browser.newPage();
    const errors = [], calls = [];
    page.on('pageerror', (e) => errors.push(String(e)));
    await page.route('**/*.supabase.co/**', (r) => { calls.push(r.request().url()); r.abort(); });
    await page.goto(BASE);
    await page.waitForSelector('#lkAuthEmail', { timeout: 8000 });
    check(true, 'Real mode opens on the team sign-in screen');
    check(await page.evaluate(() => typeof window.supabase?.createClient === 'function' && !!window.pdfjsLib && !!window.PDFLib && !!window.jspdf), 'Bundled libraries load (Supabase, pdf.js, pdf-lib, jsPDF)');
    check(calls.filter((u) => !/\/auth\/v1\/(user|token)/.test(u)).length === 0, 'No data requests before sign-in', calls.join(', '));
    check(errors.length === 0, 'Real mode: no script errors', errors.join(' | '));
    await page.close();
  }

  // ---------- demo ----------
  const ctx = await browser.newContext({ viewport: { width: 1440, height: 900 }, acceptDownloads: true });
  const page = await ctx.newPage();
  const errors = [];
  page.on('pageerror', (e) => errors.push(String(e)));
  page.on('console', (m) => { if (m.type() === 'error' && !/fonts\.g/.test(m.text())) errors.push(m.text()); });
  page.on('dialog', (d) => d.accept());
  await page.route('**/*.supabase.co/**', (r) => r.abort());
  await page.goto(BASE + '?demo');
  await page.fill('#lkAuthEmail', 'you@levinkong.com');
  await page.click('#lkAuthBtn');
  await page.waitForSelector('#lkAuth', { state: 'detached', timeout: 10000 });
  await page.waitForFunction(() => window.LK_DEMO_DB.deals.length === 2, null, { timeout: 5000 });
  check(true, 'Team member signs in; sample deals are saved to the database');
  await page.waitForFunction(() => /Saved/.test(document.getElementById('syncStatusText').textContent), null, { timeout: 5000 }).catch(() => {});
  check(/Saved/.test(await page.textContent('#syncStatusText')), 'Sync indicator shows "Saved"', await page.textContent('#syncStatusText'));
  check(await page.isVisible('#teamSignOut'), 'Sign out button shown');
  check(await page.isVisible('[data-action="open-backup"]') || await page.$eval('[data-action="open-backup"]', (e) => !e.classList.contains('hidden')), 'Admin sees Backup & transfer');

  // Edit a deal: change stage
  const dealId = await page.evaluate(() => window.LK_DEMO_DB.deals.find((d) => d.data.address && /Third/.test(d.data.address)).id);
  await page.selectOption('#headerStageSelect', 'review');
  await page.evaluate(() => document.activeElement && document.activeElement.blur());
  await page.waitForFunction((id) => window.LK_DEMO_DB.deals.find((d) => d.id === id).data.stage === 'review', dealId, { timeout: 5000 }).catch(() => {});
  const saved = await page.evaluate((id) => window.LK_DEMO_DB.deals.find((d) => d.id === id), dealId);
  check(saved.data.stage === 'review' && saved.updated_by && saved.updated_at, 'Changing a deal saves it (with who and when)', JSON.stringify({ stage: saved.data.stage, by: saved.updated_by }));

  // Upload a document through the scanner
  const pdf = await tinyPdf(page, 'JPMorgan Chase Bank, N.A.\nChase Total Checking Statement\nJohn Apple\nStatement Period: October 1, 2026 through October 31, 2026\nAccount Number: XXXXXX4821\nBeginning Balance $41,220.18\nDeposits and Additions $12,400.00\nEnding Balance $48,912.55');
  await page.setInputFiles('#scannerFileInput', { name: 'chase-october.pdf', mimeType: 'application/pdf', buffer: pdf });
  await page.waitForFunction((id) => Object.values(window.LK_DEMO_DB.deals.find((d) => d.id === id).data.docs || {}).some((x) => x.name === 'chase-october.pdf'), dealId, { timeout: 15000 }).catch(() => {});
  const doc = await page.evaluate((id) => Object.values(window.LK_DEMO_DB.deals.find((d) => d.id === id).data.docs || {}).find((x) => x.name === 'chase-october.pdf'), dealId);
  check(doc && /^sb:team-files\/\d{4}-\d{2}\//.test(doc.blobId), 'Uploaded document is stored in the private bucket and recorded on the deal', JSON.stringify(await page.evaluate(() => ({ uploads: window.LK_DEMO_LOG.filter((x) => x[0] === 'upload'), docs: window.LK_DEMO_DB.deals.map((r) => [r.id, Object.values(r.data.docs || {}).map((x) => x.name)]), writes: window.LK_DEMO_LOG.filter((x) => x[1] === 'deals' && x[0] !== 'select').map((x) => [x[0], x[2] && x[2].id, x[2] && x[2].data ? Object.keys(x[2].data.docs || {}).length : null]).slice(-5), queue: (document.getElementById('reviewQueuePanel') || {}).innerText }))));
  check(doc && await page.evaluate((b) => !!window.LK_DEMO_FILES[b.slice(3)], doc.blobId), 'The file bytes are in storage');

  // Live update from a teammate
  await page.evaluate((id) => {
    const row = window.LK_DEMO_DB.deals.find((d) => d.id === id);
    const data = JSON.parse(JSON.stringify(row.data)); data.clientName = 'Teammate Edited Buyer';
    return window.LK_DEMO_CLIENT.from('deals').update({ data }).eq('id', id);
  }, dealId);
  await page.waitForFunction(() => document.body.innerText.includes('Teammate Edited Buyer'), null, { timeout: 5000 }).catch(() => {});
  check(await page.evaluate(() => document.body.innerText.includes('Teammate Edited Buyer')), 'A teammate\'s change appears without reloading');

  // Bookmarked PDF package
  await page.click('[data-tab="export"], button:has-text("5. Export Bookmarked PDF")');
  await page.waitForSelector('[data-action="export-bookmarked-pdf"]', { state: 'visible', timeout: 5000 });
  const [pkg] = await Promise.all([page.waitForEvent('download', { timeout: 30000 }), page.click('[data-action="export-bookmarked-pdf"]')]);
  const pkgPath = await pkg.path();
  const head = fs.readFileSync(pkgPath).subarray(0, 5).toString();
  check(head === '%PDF-' && fs.statSync(pkgPath).size > 2000, 'Board package PDF builds and downloads', pkg.suggestedFilename() + ' ' + fs.statSync(pkgPath).size);

  // Backup export (encrypted with a passphrase)
  await page.click('[data-action="open-backup"]');
  await page.waitForSelector('#backupModal:not(.hidden)');
  check((await page.textContent('#backupCounts')).includes('1 stored document'), 'Backup counts the uploaded document', await page.textContent('#backupCounts'));
  await page.fill('#backupPass1', 'correct horse battery');
  await page.fill('#backupPass2', 'correct horse battery');
  const [bk] = await Promise.all([page.waitForEvent('download', { timeout: 30000 }), page.click('#backupExportBtn')]);
  const backupPath = await bk.path();
  const backupText = fs.readFileSync(backupPath, 'utf8');
  check(backupText.length > 1000 && !backupText.includes('Chase Bank statement') && !backupText.includes('John & Joan'), 'Backup downloads, encrypted (no readable client data inside)');

  // Restore into a brand-new, empty portal: the path a real backup takes onto Supabase.
  {
    const rctx = await browser.newContext({ viewport: { width: 1440, height: 900 } });
    const rp = await rctx.newPage();
    const rerr = [];
    rp.on('pageerror', (e) => rerr.push(String(e)));
    rp.on('dialog', (d) => d.accept());
    await rp.route('**/*.supabase.co/**', (r) => r.abort());
    // Start empty: no sample deals.
    await rp.addInitScript(() => { Object.defineProperty(window, '__lkNoSeed', { value: true }); });
    await rp.goto(BASE + '?demo&empty');
    await rp.fill('#lkAuthEmail', 'you@levinkong.com');
    await rp.click('#lkAuthBtn');
    await rp.waitForSelector('#lkAuth', { state: 'detached', timeout: 10000 });
    check(await rp.evaluate(() => window.LK_DEMO_DB.deals.length) === 0, 'Fresh portal starts with no deals');
    await rp.click('[data-action="open-backup"]');
    await rp.waitForSelector('#backupModal:not(.hidden)');
    await rp.setInputFiles('#restoreFile', backupPath);
    await rp.fill('#restorePass', 'correct horse battery');
    await rp.waitForTimeout(300);
    await rp.click('#restoreBtn');
    await rp.waitForFunction(() => window.LK_DEMO_DB.deals.length === 2 && Object.keys(window.LK_DEMO_FILES).length >= 1, null, { timeout: 30000 }).catch(() => {});
    const r = await rp.evaluate(() => ({ deals: window.LK_DEMO_DB.deals.length, files: Object.keys(window.LK_DEMO_FILES), doc: window.LK_DEMO_DB.deals.flatMap((d) => Object.values(d.data.docs || {})).find((x) => x.name === 'chase-october.pdf') }));
    check(r.deals === 2, 'Restoring the backup recreates the deals in the database', JSON.stringify(r.deals));
    check(r.doc && r.doc.blobId.startsWith('sb:team-files/') && r.files.includes(r.doc.blobId.slice(3)), 'Restored documents are re-uploaded to storage and linked', JSON.stringify(r.doc && r.doc.blobId));
    const bytes = r.doc && await rp.evaluate(async (path) => new TextDecoder().decode(new Uint8Array(await window.LK_DEMO_FILES[path].arrayBuffer()).slice(0, 5)), r.doc.blobId.slice(3));
    check(bytes === '%PDF-', 'Restored file is the real PDF', bytes);
    check(rerr.length === 0, 'Restore: no script errors', rerr.join(' | '));
    await rctx.close();
  }
  await page.keyboard.press('Escape');
  if (SHOTS) await page.screenshot({ path: SHOTS + '/t3-after-tests.png' });

  check(errors.length === 0, 'Demo: no script errors', errors.join(' | '));

  // ---------- non-admin team member: no Backup & transfer ----------
  const p2 = await browser.newPage();
  await p2.route('**/*.supabase.co/**', (r) => r.abort());
  await p2.addInitScript(() => { window.__demoNotAdmin = true; });
  await p2.goto(BASE + '?demo');
  await p2.evaluate(() => { window.LK_DEMO_DB.profiles[0].is_admin = false; });
  await p2.fill('#lkAuthEmail', 'teammate@levinkong.com');
  await p2.click('#lkAuthBtn');
  await p2.waitForSelector('#lkAuth', { state: 'detached', timeout: 10000 });
  check(await p2.$eval('[data-action="open-backup"]', (e) => e.classList.contains('hidden')), 'Non-admin team member doesn\'t see Backup & transfer');
  await p2.close();

  // ---------- client account: no access ----------
  const p3 = await browser.newPage();
  await p3.route('**/*.supabase.co/**', (r) => r.abort());
  await p3.goto(BASE + '?demo');
  await p3.evaluate(() => { window.LK_DEMO_DB.profiles[0].role = 'client'; });
  await p3.fill('#lkAuthEmail', 'client@example.com');
  await p3.click('#lkAuthBtn');
  await p3.waitForSelector('text=No team access', { timeout: 10000 });
  check(await p3.evaluate(() => window.LK_DEMO_LOG.every((x) => x[1] !== 'deals')), 'A client account sees "No team access" and no deals are loaded');
  await p3.close();

  await browser.close();
  console.log(failures ? `\n${failures} FAILED` : '\nALL TEAM PORTAL TESTS PASSED');
  process.exit(failures ? 1 : 0);
})().catch((e) => { console.error(e); process.exit(1); });
