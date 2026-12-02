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
- [ ] Client page
- [ ] Team portal moved from claude.ai onto Supabase
- [ ] "Invite client" button (Supabase Edge Function)
- [ ] Hosting and DNS

`legacy/levinkong-board-portal.html` is the current claude.ai version of the team portal, kept as the starting point for the move.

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
cat supabase/tests/local_supabase_stub.sql supabase/migrations/*.sql supabase/tests/rls_test.sql | psql -v ON_ERROR_STOP=1 -d lktest
```

The last line printed should be `ALL ACCESS-RULE TESTS PASSED`. Any broken rule stops the run with a `FAIL:` message.

### On the live project

Paste `supabase/tests/live_check.sql` into the Supabase **SQL Editor** and click **Run**. It acts as a team member, three clients and a signed-out visitor against the real rules, then undoes everything it created. The last row of the result should read `ALL 55 CHECKS PASSED`.

## Setting up Supabase (once)

1. Create a project at supabase.com (region: US East). The Pro plan is recommended for client documents; free projects pause after a week of inactivity.
2. **Authentication → Providers → Email:** keep it on. **Authentication → Sign In / Up:** turn **off** "Allow new users to sign up", so only invited people can log in.
3. **SQL Editor:** run each file in `supabase/migrations/` in order (`0001_init.sql`, then `0002_grants.sql`), each as its own query.
4. Invite each team member (**Authentication → Users → Invite user**), then promote them in the SQL Editor:

   ```sql
   update public.profiles set role = 'team' where email = 'teammate@levinkong.com';
   ```

5. Turn on multi-factor authentication for team accounts.
