// Public settings for the team portal. The publishable key is meant to be
// public: what it can do is limited by the database's access rules.
// NEVER put the secret (sb_secret_...) key in this file or anywhere on the site.
window.LK_CONFIG = {
  supabaseUrl: 'https://dwvmbfxhvhdwrqhsmxrl.supabase.co',
  supabaseKey: 'sb_publishable_uh5aZGLCZfboXkEw4RhTKA_FraQ0Dru',
  maxFileBytes: 20 * 1024 * 1024,
  firmName: 'LevinKong',
  supportEmail: '' // optional fallback contact shown when a deal has no agent email
};
