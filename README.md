# LevinKong Board Package Portal

Two sites on one secure backend:

| Site | Who | What they can see |
|---|---|---|
| Team portal (`portal.levinkong.com`, planned) | LevinKong team | Every deal, the pipeline, building templates, documents, financials |
| Client page (`clients.levinkong.com`, planned) | Invited clients | Only their own deal: open items, status, due date, fees, and the files they uploaded |

The backend is [Supabase](https://supabase.com) (Postgres database, logins, private file storage).

## Status

- [x] Database schema and access rules (`supabase/migrations/`)
- [x] Automated tests for the access rules (`supabase/tests/`)
- [x] Client page (`clients/`), not yet hosted
- [x] Team portal moved onto Supabase (`team/`): sign-in, shared live data, private files. Client tools (invite, review uploads, send forms) are next.
- [ ] "Invite client" button (Supabase Edge Function)
- [ ] Hosting and DNS

`legacy/levinkong-board-portal.html` is the current claude.ai version of the team portal, kept as the starting point for the move.

## Client page (`clients/`)

A plain static site: `index.html`, `config.js` (Supabase URL and the public *publishable* key), and the Supabase browser library bundled in `vendor/`. No build step.

- **Sign-in:** clients enter their email and get a one-time sign-in link. They need no password. Only invited emails can sign in, and the page shows the same message whether or not an address is invited, so it never reveals who is a client.
- **What they see:** their deal's stage, due date, a progress bar, open items grouped by section, building fees and agent contact. If they have more than one deal, they can switch between them.
- **Uploads:** clients drag and drop or browse, up to 20 MB each, as PDF, photos, Word, Excel, CSV or text. Each file goes to `client-uploads/<deal>/<their id>/` and shows as "Sent, awaiting review" until the team files it. The team can return a file with a note.
- **From your agent:** documents and forms the team sends. A *document* is a download, such as house rules or a form to print and sign, with an optional "upload the signed copy" box. A *form* is completed online: each PDF field the team chose becomes a plain question, with answers the team already knows pre-filled and marked "From your agent". The client can save for later, preview the filled PDF, then submit. The completed PDF is filed under its checklist item as a normal upload for review. Fillable PDFs are filled field by field; on flat or scanned PDFs, answers are written next to the labels (`pdf-fill.js`, the same engine the team portal uses). Each form goes only to the clients the team picks, and each person's answers are private to them and the team (`supabase/migrations/0003_client_forms.sql`).
- **Demo:** open `index.html?demo` to try it with sample data. Nothing is sent anywhere in demo mode.
- **Tests:** serve the folder (`cd clients && python3 -m http.server 8765`), then run `node clients/tests/client_page.test.js`. `python3 clients/tests/build_demo_file.py out.html` builds a one-file demo that opens from disk.

Before going live, in Supabase:
1. Go to **Authentication → URL Configuration**. Set **Site URL** to `https://clients.levinkong.com`, and add `https://clients.levinkong.com/**` under **Redirect URLs**.
2. Optionally, edit **Authentication → Emails → Magic Link** to brand the sign-in email.
3. Supabase's built-in email sender is rate-limited and meant for testing. For real clients, set up custom SMTP under **Authentication → Emails → SMTP Settings**, for example with Resend or Postmark.

## Team portal (`team/`)

The claude.ai portal (`legacy/`) with its storage swapped for Supabase. Everything else (pipeline, checklists, scanner, building application auto-fill, bookmarked PDF export) is the same code.

- **Sign-in:** email link, team accounts only. A client account that opens it sees "No team access" and loads nothing.
- **Data:** deals, buildings and branding live in the `deals`, `buildings` and `settings` tables. Changes save automatically and appear live for teammates. Your own saves aren't re-applied, and a teammate's change updates the deal in place, so an upload in progress is never lost.
- **Files:** private `documents` bucket under `team-files/<year-month>/`. A blob id is `sb:<path>`.
- **Backup & transfer:** admins only (`profiles.is_admin`, set in the SQL Editor; see setup). The backup is encrypted with a passphrase. Restoring a claude.ai backup here re-uploads its files into Supabase, which is how existing deals move over.
- **Not available off claude.ai:** the AI helpers (document "Ask" and the application helpers). They hide themselves; everything else works.
- **Libraries are bundled** in `team/vendor/` (pdf.js, pdf-lib, jsPDF, Supabase). Styling is a compiled `tailwind.css`. Rebuild it after changing class names with `npx tailwindcss@3.4.17 -c team/tailwind.config.js -i team/tailwind.src.css -o team/tailwind.css --minify`.
- **Demo and tests:** `team/index.html?demo` (add `&empty` to start with no deals). To test, serve `team/` (`python3 -m http.server 8766`) and run `node team/tests/team_portal.test.js`. `python3 team/tests/build_demo_file.py out.html` builds a one-file demo.

## How privacy is enforced

These rules live in the database (row-level security), so they hold even if someone edits the web page:

- **Every new login is a client.** Team members are promoted by hand (below). No one can change their own role.
- **Clients never read the `deals` table.** They get `client_deal_status(deal_id)`, which returns only address, unit, deal type, stage, due date, checklist items (name, section, status, client note), building fees and the agent's contact details. Never financials, document text, compliance checks or application form values.
- **A client sees only the deals they were invited to** (`deal_clients`), and only **the files they uploaded themselves**. That holds even for two clients on the same deal, such as spouses.
- **Clients can add files** only to `client-uploads/<their deal>/<their user id>/` in the private `documents` bucket, and can withdraw one only until the team files it.
- **Signed-out visitors see nothing.**

## Running the access-rule tests

The tests run on a plain local Postgres 16 with a small stand-in for Supabase's `auth` and `storage` schemas:

```bash
createdb lktest
cat supabase/tests/local_supabase_stub.sql supabase/migrations/*.sql supabase/tests/rls_test.sql supabase/tests/rls_forms_test.sql | psql -v ON_ERROR_STOP=1 -d lktest
```

The run should print `ALL ACCESS-RULE TESTS PASSED` and finish with `ALL FORM ACCESS-RULE TESTS PASSED`. Any broken rule stops the run with a `FAIL:` message.

### On the live project

Paste `supabase/tests/live_check.sql` into the Supabase **SQL Editor** and click **Run**. It acts as a team member, three clients and a signed-out visitor against the real rules, then undoes everything it created. The last row of the result should read `ALL 75 CHECKS PASSED`.

## Setting up Supabase (once)

1. Create a project at supabase.com (region: US East). The Pro plan is recommended for client documents; free projects pause after a week of inactivity.
2. **Authentication → Providers → Email:** keep it on. **Authentication → Sign In / Up:** turn **off** "Allow new users to sign up", so only invited people can log in.
3. **SQL Editor:** run each file in `supabase/migrations/` in order (`0001_init.sql`, `0002_grants.sql`, `0003_client_forms.sql`, `0004_admins.sql`), each as its own query.
4. Invite each team member (**Authentication → Users → Invite user**), then promote them in the SQL Editor:

   ```sql
   update public.profiles set role = 'team' where email = 'teammate@levinkong.com';
   ```

   Make the people who may use Backup & transfer admins:

   ```sql
   update public.profiles set is_admin = true where email = 'you@levinkong.com';
   ```

5. Turn on multi-factor authentication for team accounts.
