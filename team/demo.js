// Demo backend for the team portal (loaded only with ?demo).
// A pretend Supabase client that keeps everything in memory, so the portal's
// real code runs end to end without an account. Nothing leaves the browser,
// and reloading the page starts over.
(function () {
  'use strict';
  const me = { id: '00000000-demo-4000-8000-00000000team', email: 'you@levinkong.com' };
  const KEYS = { deals: 'id', buildings: 'id', settings: 'key', profiles: 'id', deal_clients: ['deal_id', 'user_id'], client_uploads: 'id', client_forms: 'id', client_form_recipients: ['form_id', 'user_id'], client_form_responses: ['form_id', 'user_id'] };
  const db = {
    profiles: [{ id: me.id, role: 'team', is_admin: true, full_name: 'Demo Team Member', email: me.email, created_at: new Date().toISOString() }],
    deals: [], buildings: [], settings: [], deal_clients: [], client_uploads: [], client_forms: [], client_form_recipients: [], client_form_responses: []
  };
  const files = {};
  let session = null;
  const authListeners = [], changeListeners = [];
  const wait = (ms) => new Promise((r) => setTimeout(r, ms));
  const ok = (data) => ({ data, error: null });
  const fail = (message) => ({ data: null, error: { message } });
  const clone = (x) => JSON.parse(JSON.stringify(x));
  const keyOf = (table, row) => { const k = KEYS[table]; return Array.isArray(k) ? k.map((c) => row[c]).join('|') : row[k]; };
  window.LK_DEMO_LOG = [];
  window.LK_DEMO_DB = db;
  window.LK_DEMO_FILES = files;

  function notify(table, eventType, row) {
    changeListeners.filter((l) => l.table === table).forEach((l) => setTimeout(() => l.cb({ eventType, new: eventType === 'DELETE' ? {} : row, old: eventType === 'DELETE' ? row : {} }), 30));
  }

  function query(table) {
    if (!db[table]) db[table] = [];
    const q = { filters: [], order: null, asc: true, one: null, op: 'select', payload: null, cols: '*' };
    const match = (r) => q.filters.every(([kind, c, v]) => kind === 'eq' ? r[c] === v : kind === 'in' ? v.includes(r[c]) : kind === 'like' ? new RegExp('^' + v.replace(/[.+?^${}()|[\]\\]/g, '\\$&').replace(/%/g, '.*') + '$').test(String(r[c])) : true);
    async function run() {
      await wait(40);
      if (!session) return fail('JWT required');
      window.LK_DEMO_LOG.push([q.op, table, q.payload, q.filters]);
      const rows = db[table];
      if (q.op === 'select') {
        let out = rows.filter(match).map(clone);
        if (q.order) out.sort((a, b) => (a[q.order] < b[q.order] ? -1 : a[q.order] > b[q.order] ? 1 : 0) * (q.asc ? 1 : -1));
        if (q.one) { if (out.length > 1) return fail('multiple rows'); if (!out.length) return q.one === 'single' ? fail('no rows') : ok(null); return ok(out[0]); }
        return ok(out);
      }
      if (q.op === 'insert' || q.op === 'upsert') {
        const list = (Array.isArray(q.payload) ? q.payload : [q.payload]).map((r) => {
          const row = clone(r);
          if (KEYS[table] === 'id' && !row.id) row.id = (crypto.randomUUID && crypto.randomUUID()) || 'id' + Math.random().toString(36).slice(2);
          if (!row.created_at) row.created_at = new Date().toISOString();
          return row;
        });
        const saved = [];
        for (const row of list) {
          const i = rows.findIndex((x) => keyOf(table, x) === keyOf(table, row));
          if (i >= 0 && q.op === 'insert') return fail('duplicate key value violates unique constraint');
          if (i >= 0) { rows[i] = { ...rows[i], ...row }; saved.push(rows[i]); notify(table, 'UPDATE', rows[i]); }
          else { rows.push(row); saved.push(row); notify(table, 'INSERT', row); }
        }
        return ok(q.one ? clone(saved[0]) : q.wantRows ? clone(saved) : null);
      }
      if (q.op === 'update') {
        const hit = rows.filter(match);
        hit.forEach((r) => { Object.assign(r, clone(q.payload)); notify(table, 'UPDATE', r); });
        return ok(q.one ? clone(hit[0] || null) : q.wantRows ? clone(hit) : null);
      }
      if (q.op === 'delete') {
        const hit = rows.filter(match);
        db[table] = rows.filter((r) => !hit.includes(r));
        hit.forEach((r) => notify(table, 'DELETE', r));
        return ok(q.wantRows ? clone(hit) : null);
      }
      return fail('unsupported');
    }
    const api = {
      select(cols) { if (q.op !== 'select') q.wantRows = true; q.cols = cols; return api; },
      eq(c, v) { q.filters.push(['eq', c, v]); return api; },
      in(c, v) { q.filters.push(['in', c, v]); return api; },
      like(c, v) { q.filters.push(['like', c, v]); return api; },
      order(c, o) { q.order = c; q.asc = !(o && o.ascending === false); return api; },
      limit() { return api; },
      single() { q.one = 'single'; return api; },
      maybeSingle() { q.one = 'maybe'; return api; },
      insert(p) { q.op = 'insert'; q.payload = p; return api; },
      upsert(p) { q.op = 'upsert'; q.payload = p; return api; },
      update(p) { q.op = 'update'; q.payload = p; return api; },
      delete() { q.op = 'delete'; return api; },
      then(res, rej) { return run().then(res, rej); }
    };
    return api;
  }

  window.LK_DEMO_CLIENT = {
    auth: {
      onAuthStateChange(cb) { authListeners.push(cb); setTimeout(() => cb('INITIAL_SESSION', session), 0); return { data: { subscription: { unsubscribe() {} } } }; },
      async getSession() { return ok({ session }); },
      async signInWithOtp({ email }) {
        await wait(300);
        window.LK_DEMO_LOG.push(['otp', email]);
        // In the demo, "clicking the emailed link" happens by itself after a moment.
        setTimeout(() => { session = { user: { ...me, email } }; db.profiles[0].email = email; authListeners.forEach((cb) => cb('SIGNED_IN', session)); }, 1200);
        return ok({});
      },
      async signOut() { session = null; authListeners.forEach((cb) => cb('SIGNED_OUT', null)); return ok(null); }
    },
    from: query,
    async rpc() { return fail('not available in the demo'); },
    functions: {
      async invoke(name, { body } = {}) {
        await wait(400);
        window.LK_DEMO_LOG.push(['function', name, body]);
        if (window.LK_DEMO_FUNCTIONS && window.LK_DEMO_FUNCTIONS[name]) return window.LK_DEMO_FUNCTIONS[name](body, db);
        return fail('function not available in the demo');
      }
    },
    channel() {
      const ch = {
        on(_type, filter, cb) { changeListeners.push({ table: filter.table, cb }); return ch; },
        subscribe(cb) { setTimeout(() => cb && cb('SUBSCRIBED'), 20); return ch; },
        unsubscribe() {}
      };
      return ch;
    },
    storage: {
      from() {
        return {
          async upload(path, file) { await wait(120); if (!session) return fail('unauthorized'); if (files[path]) return fail('The resource already exists'); files[path] = file; window.LK_DEMO_LOG.push(['upload', path]); return ok({ path }); },
          async download(path) { await wait(60); return files[path] ? ok(files[path]) : fail('Object not found'); },
          async remove(paths) { await wait(40); paths.forEach((p) => delete files[p]); window.LK_DEMO_LOG.push(['remove', paths]); return ok(paths); },
          async createSignedUrl(path) { await wait(40); return files[path] ? ok({ signedUrl: URL.createObjectURL(files[path]) }) : fail('Object not found'); }
        };
      }
    }
  };
})();
