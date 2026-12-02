-- Explicit table and function privileges.
--
-- Newer Supabase projects no longer grant the API roles access to new tables
-- automatically, so without this even team members (and the service role)
-- get "permission denied". Row-level security from 0001 still decides WHICH
-- rows each person sees; these grants only let the request reach the table.
-- Signed-out visitors (anon) still get nothing.

grant usage on schema public to authenticated, service_role;

-- Team data: RLS limits these to team members.
grant select, insert, update, delete
  on public.deals, public.buildings, public.settings,
     public.deal_clients, public.client_uploads
  to authenticated;

-- Profiles: read (own row, or all for team) and change only full_name.
grant select on public.profiles to authenticated;
grant update (full_name) on public.profiles to authenticated;

-- The service role (server-side only: the Invite-client function, admin
-- scripts) gets full access. Its key must never be put in a web page.
grant all
  on public.profiles, public.deals, public.buildings, public.settings,
     public.deal_clients, public.client_uploads
  to service_role;

-- Helper functions used inside the access rules. Storage rules run them for
-- signed-out visitors too, so anon may call them; they only ever answer about
-- the caller, which for a signed-out visitor is always "no".
grant execute on function public.is_team() to anon, authenticated, service_role;
grant execute on function public.is_deal_client(text) to anon, authenticated, service_role;
grant execute on function public.client_upload_allowed(text, text, uuid, text) to anon, authenticated, service_role;
grant execute on function public.client_deal_status(text) to service_role;
grant execute on function public.my_client_deals() to service_role;
