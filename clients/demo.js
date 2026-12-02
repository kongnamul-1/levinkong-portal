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
  let session = null;
  const listeners = [];
  const wait = (ms) => new Promise((r) => setTimeout(r, ms));
  const ok = (data) => ({ data, error: null });
  const fail = (message) => ({ data: null, error: { message } });
  const myFolder = (deal) => `client-uploads/${deal}/${user.id}/`;
  const emit = (ev) => listeners.forEach((cb) => cb(ev, session));
  window.LK_DEMO_LOG = [];

  function query(table) {
    const q = { filters: [], order: null };
    const run = async () => {
      await wait(60);
      if (!session) return fail('not signed in');
      if (table !== 'client_uploads') return fail('permission denied');
      let rows = uploads.filter((u) => q.filters.every(([c, v]) => u[c] === v));
      if (q.order) rows = rows.slice().sort((a, b) => (a[q.order] < b[q.order] ? -1 : 1));
      return ok(rows.map((r) => ({ ...r })));
    };
    const api = {
      select() { return api; },
      eq(c, v) { q.filters.push([c, v]); return api; },
      order(c) { q.order = c; return api; },
      then(res, rej) { return run().then(res, rej); },
      async insert(row) {
        await wait(80);
        window.LK_DEMO_LOG.push(['insert', table, row]);
        if (!session || table !== 'client_uploads') return fail('permission denied');
        if (!deals[row.deal_id]) return fail('new row violates row-level security policy');
        if (!row.storage_path.startsWith(myFolder(row.deal_id)) || row.storage_path.includes('..')) return fail('new row violates row-level security policy');
        if ((row.status || 'new') !== 'new' || (row.uploaded_by && row.uploaded_by !== user.id)) return fail('new row violates row-level security policy');
        uploads.push({ id: 'u' + Math.random().toString(36).slice(2, 9), status: 'new', team_note: '', created_at: new Date().toISOString(), item_id: null, ...row });
        return ok(null);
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
            const f = files[path];
            return ok({ signedUrl: f ? URL.createObjectURL(f) : 'data:text/plain,Sample%20file%20(demo%20mode)' });
          }
        };
      }
    }
  };
})();
