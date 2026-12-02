// Demo backend for the client page (loaded only with ?demo).
// A pretend Supabase client holding sample data in memory. It enforces the
// same folder and status rules as the real database, so the page's real
// code paths are exercised. Nothing leaves the browser.
(function () {
  'use strict';
  const user = { id: '00000000-demo-4000-8000-0000000000a1', email: 'alex.client@example.com' };
  const iso = (days) => { const d = new Date(); d.setDate(d.getDate() + days); return d.toISOString().slice(0, 10); };
  const deals = {
    'deal_demo1': {
      id: 'deal_demo1', address: '123 Third Avenue', unit: '14B', buildingType: 'Co-op Sale', stage: 'collecting', dueDate: iso(12),
      agent: { name: 'Jordan Levin', title: 'Licensed Associate Real Estate Broker', email: 'agent@example.com', phone: '(212) 555-0194' },
      items: [
        { id: 'r1', category: 'Application & Disclosures', name: 'Purchase application', note: 'Signed by all purchasers.', status: 'received' },
        { id: 'r2', category: 'Application & Disclosures', name: 'Credit & background check authorization', note: 'Sign and date for both applicants.', status: 'missing' },
        { id: 'r3', category: 'Financial & Tax Documents', name: 'Federal tax returns (last 2 years)', note: 'All pages and schedules.', status: 'missing' },
        { id: 'r4', category: 'Financial & Tax Documents', name: 'REBNY financial statement', note: 'Your agent will send it for signature.', status: 'pending' },
        { id: 'r5', category: 'Asset & Bank Verification', name: 'Bank statements (last 2 months)', note: 'Every page, including blank ones.', status: 'missing' },
        { id: 'r6', category: 'Asset & Bank Verification', name: 'Brokerage / retirement statements', note: '', status: 'received' },
        { id: 'r7', category: 'Employment', name: 'Employment verification letter', note: 'On company letterhead: title, salary, start date.', status: 'received' },
        { id: 'r8', category: 'Reference Letters', name: 'Two personal reference letters', note: '', status: 'missing' }
      ],
      fees: [
        { name: 'Application fee', amount: '$650', method: 'Certified check to managing agent' },
        { name: 'Credit check', amount: '$150 per applicant', method: 'Check' },
        { name: 'Move-in deposit', amount: '$1,000', method: 'Refundable' }
      ],
      updatedAt: new Date().toISOString()
    },
    'deal_demo2': {
      id: 'deal_demo2', address: '565 Broome Street', unit: '24A', buildingType: 'Condo Lease', stage: 'submitted', dueDate: iso(-3),
      agent: { name: 'Jordan Levin', title: '', email: 'agent@example.com', phone: '(212) 555-0194' },
      items: [
        { id: 's1', category: 'Application', name: 'Lease application', note: '', status: 'received' },
        { id: 's2', category: 'Application', name: 'Photo ID', note: '', status: 'received' }
      ],
      fees: [], updatedAt: new Date().toISOString()
    }
  };
  let uploads = [
    { id: 'u1', deal_id: 'deal_demo1', item_id: 'r7', file_name: 'employment-letter.pdf', size_bytes: 182000, status: 'imported', team_note: '', created_at: new Date(Date.now() - 864e5).toISOString(), storage_path: `client-uploads/deal_demo1/${user.id}/1-employment-letter.pdf` },
    { id: 'u2', deal_id: 'deal_demo1', item_id: 'r5', file_name: 'chase-october.pdf', size_bytes: 420000, status: 'new', team_note: '', created_at: new Date(Date.now() - 36e5).toISOString(), storage_path: `client-uploads/deal_demo1/${user.id}/2-chase-october.pdf` },
    { id: 'u3', deal_id: 'deal_demo1', item_id: 'r8', file_name: 'reference-draft.docx', size_bytes: 24000, status: 'rejected', team_note: 'This one isn’t signed. Please send a signed copy.', created_at: new Date(Date.now() - 72e5).toISOString(), storage_path: `client-uploads/deal_demo1/${user.id}/3-reference-draft.docx` }
  ];
  const files = {}; // storage_path -> Blob
  window.LK_DEMO_FILES = files; // lets the browser tests open what was "uploaded"
  let session = null;
  const listeners = [];
  const wait = (ms) => new Promise((r) => setTimeout(r, ms));
  const ok = (data) => ({ data, error: null });
  const fail = (message) => ({ data: null, error: { message } });
  const myFolder = (deal) => `client-uploads/${deal}/${user.id}/`;
  const emit = (ev) => listeners.forEach((cb) => cb(ev, session));
  window.LK_DEMO_LOG = [];

  // Documents and forms the agent "sent" (see the team portal for how these are made).
  const forms = [
    { id: 'f1', deal_id: 'deal_demo1', item_id: 'r2', kind: 'form', title: 'Credit & background check authorization',
      instructions: 'The building runs a credit and background check on each purchaser. Please check your details, answer the rest, and submit.\nYour agent will add your e-signature page separately.',
      storage_path: 'client-shares/deal_demo1/f1/credit-authorization.pdf', file_name: 'credit-authorization.pdf', is_fillable: true,
      fields: [
        { name: 'full_name', label: 'Full legal name', type: 'text', required: true },
        { name: 'dob', label: 'Date of birth', type: 'text', required: true, help: 'MM/DD/YYYY' },
        { name: 'ssn', label: 'Social Security number', type: 'text', required: true, help: 'Only you and your LevinKong team can see this.' },
        { name: 'current_address', label: 'Current home address', type: 'text', required: true },
        { name: 'years_at_address', label: 'Years at this address', type: 'dropdown', options: ['Less than 1', '1-2', '3-5', 'More than 5'] },
        { name: 'employer', label: 'Current employer', type: 'text' },
        { name: 'prior_bankruptcy', label: 'Have you ever filed for bankruptcy?', type: 'checkbox', help: 'Check if yes.' },
        { name: 'authorize', label: 'I authorize the building to obtain my credit report and run a background check.', type: 'checkbox', required: true },
        { name: 'building', label: 'Building', type: 'text', ask: false },
        { name: 'agent', label: 'Agent', type: 'text', ask: false }
      ],
      prefill: { full_name: 'Alex Client', current_address: '40 West 12th Street, Apt 3C, New York, NY 10011', employer: 'Hudson Partners LLC', building: '123 Third Avenue, Unit 14B', agent: 'Jordan Levin' },
      status: 'sent', created_at: new Date(Date.now() - 2 * 864e5).toISOString() },
    { id: 'f2', deal_id: 'deal_demo1', item_id: null, kind: 'document', title: 'Building house rules',
      instructions: 'Please read before your board interview.',
      storage_path: 'client-shares/deal_demo1/f2/house-rules.pdf', file_name: 'house-rules.pdf', is_fillable: false, fields: [], prefill: {},
      status: 'sent', created_at: new Date(Date.now() - 864e5).toISOString() }
  ];
  let responses = [];
  const tables = { client_uploads: () => uploads, client_forms: () => forms, client_form_responses: () => responses };

  // Builds the sample PDFs the "agent" shared, as real PDF files.
  async function samplePdf(path) {
    await window.LK_ensurePdf();
    const { PDFDocument, StandardFonts, rgb } = window.PDFLib;
    const pdf = await PDFDocument.create();
    const page = pdf.addPage([612, 792]);
    const bold = await pdf.embedFont(StandardFonts.HelveticaBold), reg = await pdf.embedFont(StandardFonts.Helvetica);
    page.drawText('123 THIRD AVENUE CORPORATION', { x: 56, y: 730, size: 14, font: bold });
    if (path.includes('house-rules')) {
      page.drawText('House Rules (sample)', { x: 56, y: 705, size: 12, font: reg });
      ['1. Quiet hours are 10 pm to 8 am.', '2. Moves are permitted weekdays, 9 am to 5 pm, with a $1,000 deposit.', '3. Renovations require board approval.'].forEach((t, i) => page.drawText(t, { x: 56, y: 670 - i * 20, size: 11, font: reg }));
    } else {
      page.drawText('Authorization for Credit and Background Check (sample)', { x: 56, y: 705, size: 12, font: reg });
      const form = pdf.getForm();
      const f = forms[0].fields;
      let y = 660;
      f.forEach((fld) => {
        page.drawText(fld.label.length > 60 ? fld.label.slice(0, 60) + '...' : fld.label, { x: 56, y: y + 4, size: 9, font: reg, color: rgb(0.2, 0.2, 0.2) });
        if (fld.type === 'checkbox') { form.createCheckBox(fld.name).addToPage(page, { x: 470, y, width: 14, height: 14 }); }
        else if (fld.type === 'dropdown') { const d = form.createDropdown(fld.name); d.addOptions(fld.options); d.addToPage(page, { x: 300, y, width: 250, height: 18 }); }
        else { form.createTextField(fld.name).addToPage(page, { x: 300, y, width: 250, height: 18 }); }
        y -= 34;
      });
      page.drawText('Signature: ______________________________   Date: ____________', { x: 56, y: y - 10, size: 10, font: reg });
    }
    return new Blob([await pdf.save()], { type: 'application/pdf' });
  }

  function query(table) {
    const q = { filters: [], order: null, single: false };
    const rows = () => (tables[table] ? tables[table]() : null);
    const run = async () => {
      await wait(60);
      if (!session) return fail('not signed in');
      if (!rows()) return fail('permission denied');
      let out = rows().filter((u) => q.filters.every(([c, v]) => u[c] === v));
      if (q.order) out = out.slice().sort((a, b) => (a[q.order] < b[q.order] ? -1 : 1));
      return ok(out.map((r) => ({ ...r })));
    };
    const api = {
      select() { return api; },
      eq(c, v) { q.filters.push([c, v]); return api; },
      order(c) { q.order = c; return api; },
      then(res, rej) { return run().then(res, rej); },
      insert(row) {
        const doIt = async () => {
          await wait(80);
          window.LK_DEMO_LOG.push(['insert', table, row]);
          if (!session) return fail('permission denied');
          if (table === 'client_uploads') {
            if (!deals[row.deal_id]) return fail('new row violates row-level security policy');
            if (!row.storage_path.startsWith(myFolder(row.deal_id)) || row.storage_path.includes('..')) return fail('new row violates row-level security policy');
            if ((row.status || 'new') !== 'new' || (row.uploaded_by && row.uploaded_by !== user.id)) return fail('new row violates row-level security policy');
            const rec = { id: 'u' + Math.random().toString(36).slice(2, 9), status: 'new', team_note: '', created_at: new Date().toISOString(), item_id: null, ...row };
            uploads.push(rec); return ok(rec);
          }
          if (table === 'client_form_responses') {
            const f = forms.find((x) => x.id === row.form_id);
            if (!f || f.status !== 'sent' || 'user_id' in row || responses.some((r) => r.form_id === row.form_id)) return fail('new row violates row-level security policy');
            const rec = { user_id: user.id, submitted_at: null, upload_id: null, updated_at: new Date().toISOString(), ...row };
            responses.push(rec); return ok(rec);
          }
          return fail('permission denied');
        };
        const p = { then(res, rej) { return doIt().then(res, rej); }, select() { return { single() { return doIt(); } }; } };
        return p;
      },
      update(patch) {
        const f = [];
        const doIt = async () => {
          await wait(60);
          window.LK_DEMO_LOG.push(['update', table, patch, f]);
          if (table !== 'client_form_responses' || 'user_id' in patch || 'form_id' in patch) return fail('permission denied');
          responses.filter((r) => f.every(([c, v]) => r[c] === v) && forms.find((x) => x.id === r.form_id)?.status === 'sent').forEach((r) => Object.assign(r, patch));
          return ok(null);
        };
        const u = { eq(c, v) { f.push([c, v]); return u; }, then(res, rej) { return doIt().then(res, rej); } };
        return u;
      },
      delete() {
        return { async eq(c, v) {
          await wait(60);
          window.LK_DEMO_LOG.push(['delete', table, v]);
          uploads = uploads.filter((u) => !(u[c] === v && u.status === 'new'));
          return ok(null);
        } };
      }
    };
    return api;
  }

  window.LK_DEMO_CLIENT = {
    auth: {
      onAuthStateChange(cb) { listeners.push(cb); setTimeout(() => cb('INITIAL_SESSION', session), 0); return { data: { subscription: { unsubscribe() {} } } }; },
      async getSession() { return ok({ session }); },
      async signInWithOtp({ email, options }) {
        await wait(300);
        window.LK_DEMO_LOG.push(['otp', email, options]);
        // In the demo, "clicking the emailed link" happens automatically after a moment.
        setTimeout(() => { session = { user: { ...user, email } }; emit('SIGNED_IN'); }, 1500);
        return ok({});
      },
      async signOut() { session = null; emit('SIGNED_OUT'); return ok(null); }
    },
    async rpc(name, args) {
      await wait(80);
      if (!session) return fail('permission denied');
      if (name === 'my_client_deals') return ok(Object.values(deals).map((d) => ({ deal_id: d.id, address: d.address, unit: d.unit, stage: d.stage })));
      if (name === 'client_deal_status') return deals[args.p_deal_id] ? ok(JSON.parse(JSON.stringify(deals[args.p_deal_id]))) : fail('not found');
      return fail('unknown function');
    },
    from: query,
    storage: {
      from(bucket) {
        return {
          async upload(path, file, opts) {
            await wait(500);
            window.LK_DEMO_LOG.push(['upload', bucket, path, opts && opts.contentType]);
            const m = /^client-uploads\/([^/]+)\//.exec(path);
            if (!session || bucket !== 'documents' || !m || !deals[m[1]] || !path.startsWith(myFolder(m[1])) || path.includes('..')) return fail('new row violates row-level security policy');
            if (files[path]) return fail('The resource already exists');
            files[path] = file; return ok({ path });
          },
          async remove(paths) {
            await wait(60);
            window.LK_DEMO_LOG.push(['remove', paths]);
            paths.forEach((p) => { const u = uploads.find((x) => x.storage_path === p); if (!u || u.status === 'new') delete files[p]; });
            return ok(paths);
          },
          async createSignedUrl(path) {
            await wait(60);
            window.LK_DEMO_LOG.push(['signedUrl', path]);
            if (path.startsWith('client-shares/') && !forms.some((f) => f.storage_path === path && f.status !== 'withdrawn')) return fail('Object not found');
            if (path.startsWith('client-shares/') && !files[path]) files[path] = await samplePdf(path);
            const f = files[path];
            return ok({ signedUrl: f ? URL.createObjectURL(f) : 'data:text/plain,Sample%20file%20(demo%20mode)' });
          }
        };
      }
    }
  };
})();
