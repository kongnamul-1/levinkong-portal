-- LevinKong Board Package Portal: schema and access rules.
--
-- Two kinds of account:
--   team   - sees and edits every deal, building template and setting.
--   client - sees ONLY a cut-down status view of the deals they were invited
--            to, and only the files they uploaded themselves.
--
-- Clients never read the deals table. Their view comes from
-- client_deal_status(), which returns a fixed list of client-safe fields.
-- Every new login defaults to 'client'; team members are promoted by hand
-- (see README), so a mistake can never hand a client team access.

-- ---------------------------------------------------------------------------
-- Profiles & roles
-- ---------------------------------------------------------------------------
create table public.profiles (
  id          uuid primary key references auth.users (id) on delete cascade,
  role        text not null default 'client' check (role in ('team', 'client')),
  full_name   text not null default '',
  email       text not null default '',
  created_at  timestamptz not null default now()
);

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.profiles (id, email, full_name, role)
  values (new.id, coalesce(new.email, ''), coalesce(new.raw_user_meta_data ->> 'full_name', ''), 'client')
  on conflict (id) do nothing;
  return new;
end;
$$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

create or replace function public.is_team()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (select 1 from public.profiles where id = auth.uid() and role = 'team');
$$;

-- ---------------------------------------------------------------------------
-- Team data (team only)
-- ---------------------------------------------------------------------------
create table public.deals (
  id          text primary key,
  data        jsonb not null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  updated_by  uuid references auth.users (id) on delete set null
);

create table public.buildings (
  id          text primary key,
  data        jsonb not null,
  updated_at  timestamptz not null default now()
);

create table public.settings (
  key         text primary key,
  data        jsonb not null,
  updated_at  timestamptz not null default now()
);

-- Which client logins belong to which deal.
create table public.deal_clients (
  deal_id     text not null references public.deals (id) on delete cascade,
  user_id     uuid not null references auth.users (id) on delete cascade,
  invited_at  timestamptz not null default now(),
  invited_by  uuid references auth.users (id) on delete set null,
  primary key (deal_id, user_id)
);
create index deal_clients_user_idx on public.deal_clients (user_id);

create or replace function public.is_deal_client(p_deal_id text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (select 1 from public.deal_clients where deal_id = p_deal_id and user_id = auth.uid());
$$;

-- ---------------------------------------------------------------------------
-- Client uploads
-- ---------------------------------------------------------------------------
create table public.client_uploads (
  id               uuid primary key default gen_random_uuid(),
  deal_id          text not null references public.deals (id) on delete cascade,
  item_id          text,
  uploaded_by      uuid not null default auth.uid() references auth.users (id) on delete cascade,
  storage_path     text not null unique,
  file_name        text not null,
  mime_type        text not null default 'application/octet-stream',
  size_bytes       bigint not null default 0,
  status           text not null default 'new' check (status in ('new', 'imported', 'rejected')),
  imported_doc_id  text,
  team_note        text not null default '',
  created_at       timestamptz not null default now()
);
create index client_uploads_deal_idx on public.client_uploads (deal_id, status);

-- A client may only file uploads under their own deal, under their own name,
-- in their own storage folder, and only as 'new'.
create or replace function public.client_upload_allowed(p_deal_id text, p_path text, p_uploader uuid, p_status text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select p_uploader = auth.uid()
     and p_status = 'new'
     and public.is_deal_client(p_deal_id)
     and p_path like ('client-uploads/' || p_deal_id || '/' || auth.uid()::text || '/%')
     and p_path not like '%..%';
$$;

-- ---------------------------------------------------------------------------
-- Row level security
-- ---------------------------------------------------------------------------
alter table public.profiles       enable row level security;
alter table public.deals          enable row level security;
alter table public.buildings      enable row level security;
alter table public.settings       enable row level security;
alter table public.deal_clients   enable row level security;
alter table public.client_uploads enable row level security;

-- profiles: everyone reads their own; team reads all. No one edits roles
-- through the API (only the dashboard / service role can).
create policy profiles_select_own  on public.profiles for select using (id = auth.uid());
create policy profiles_select_team on public.profiles for select using (public.is_team());
create policy profiles_update_name on public.profiles for update
  using (id = auth.uid()) with check (id = auth.uid());
-- Column privileges stop anyone changing their own role.
revoke update on public.profiles from authenticated, anon;
grant update (full_name) on public.profiles to authenticated;

-- deals / buildings / settings: team only, for everything.
create policy deals_team     on public.deals     for all using (public.is_team()) with check (public.is_team());
create policy buildings_team on public.buildings for all using (public.is_team()) with check (public.is_team());
create policy settings_team  on public.settings  for all using (public.is_team()) with check (public.is_team());

-- deal_clients: team manages; a client sees only their own memberships.
create policy deal_clients_team on public.deal_clients for all using (public.is_team()) with check (public.is_team());
create policy deal_clients_own  on public.deal_clients for select using (user_id = auth.uid());

-- client_uploads: team does everything; a client reads, adds and withdraws
-- (while still 'new') only their own uploads on their own deals.
create policy uploads_team on public.client_uploads for all using (public.is_team()) with check (public.is_team());
create policy uploads_client_select on public.client_uploads for select
  using (uploaded_by = auth.uid() and public.is_deal_client(deal_id));
create policy uploads_client_insert on public.client_uploads for insert
  with check (public.client_upload_allowed(deal_id, storage_path, uploaded_by, status));
create policy uploads_client_delete on public.client_uploads for delete
  using (uploaded_by = auth.uid() and status = 'new' and public.is_deal_client(deal_id));

-- The anonymous role gets nothing at all.
revoke all on public.profiles, public.deals, public.buildings, public.settings,
              public.deal_clients, public.client_uploads from anon;

-- ---------------------------------------------------------------------------
-- What a client is allowed to see about their deal
-- ---------------------------------------------------------------------------
-- Returns only: address, unit, deal type, stage, due date, the checklist items
-- (name, section, status, the note written for the client), building fees and
-- the agent's contact details. Never: financials, document text, compliance
-- checks, application form values, other people's uploads.
create or replace function public.client_deal_status(p_deal_id text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  d jsonb;
  b jsonb;
begin
  if not public.is_deal_client(p_deal_id) then
    raise exception 'not found' using errcode = 'P0002';
  end if;
  select data into d from public.deals where id = p_deal_id;
  if d is null then
    raise exception 'not found' using errcode = 'P0002';
  end if;
  select data into b from public.settings where key = 'branding';

  return jsonb_build_object(
    'id',           p_deal_id,
    'address',      coalesce(d ->> 'address', ''),
    'unit',         coalesce(d ->> 'unit', ''),
    'buildingType', coalesce(d ->> 'buildingType', ''),
    'stage',        coalesce(d ->> 'stage', 'collecting'),
    'dueDate',      coalesce(d ->> 'dueDate', ''),
    'agent', jsonb_build_object(
      'name',  coalesce(d ->> 'agentName', b ->> 'agentName', ''),
      'title', coalesce(b ->> 'agentTitle', ''),
      'email', coalesce(b ->> 'agentEmail', ''),
      'phone', coalesce(b ->> 'agentPhone', '')
    ),
    'items', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id',       it ->> 'id',
               'category', coalesce(it ->> 'category', ''),
               'name',     coalesce(it ->> 'name', ''),
               'note',     coalesce(it ->> 'note', ''),
               'status',   coalesce(it ->> 'status', 'missing')
             ) order by ord)
      from jsonb_array_elements(coalesce(d -> 'items', '[]'::jsonb)) with ordinality as t(it, ord)
      where coalesce(it ->> 'status', 'missing') <> 'na'
    ), '[]'::jsonb),
    'fees', coalesce((
      select jsonb_agg(jsonb_build_object(
               'name',   coalesce(f ->> 'name', ''),
               'amount', coalesce(f ->> 'amount', ''),
               'method', coalesce(f ->> 'method', '')
             ))
      from jsonb_array_elements(coalesce(d #> '{buildingProfile,fees}', '[]'::jsonb)) as f
    ), '[]'::jsonb),
    'updatedAt', (select updated_at from public.deals where id = p_deal_id)
  );
end;
$$;

-- The deals this client was invited to, with just enough to list them.
create or replace function public.my_client_deals()
returns table (deal_id text, address text, unit text, stage text)
language sql
stable
security definer
set search_path = public
as $$
  select dc.deal_id, coalesce(d.data ->> 'address', ''), coalesce(d.data ->> 'unit', ''), coalesce(d.data ->> 'stage', 'collecting')
  from public.deal_clients dc
  join public.deals d on d.id = dc.deal_id
  where dc.user_id = auth.uid()
  order by d.created_at desc;
$$;

revoke execute on function public.client_deal_status(text) from anon, public;
revoke execute on function public.my_client_deals() from anon, public;
grant execute on function public.client_deal_status(text) to authenticated;
grant execute on function public.my_client_deals() to authenticated;

-- ---------------------------------------------------------------------------
-- File storage: one private bucket.
--   deals/<deal_id>/...                      team documents (team only)
--   buildings/<building_id>/...              blank application forms (team only)
--   client-uploads/<deal_id>/<user_id>/...   a client's own uploads
-- ---------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit)
values ('documents', 'documents', false, 20971520)
on conflict (id) do update set public = false, file_size_limit = 20971520;

create policy documents_team on storage.objects for all
  using (bucket_id = 'documents' and public.is_team())
  with check (bucket_id = 'documents' and public.is_team());

create policy documents_client_select on storage.objects for select
  using (
    bucket_id = 'documents'
    and (storage.foldername(name))[1] = 'client-uploads'
    and (storage.foldername(name))[3] = auth.uid()::text
    and public.is_deal_client((storage.foldername(name))[2])
  );

create policy documents_client_insert on storage.objects for insert
  with check (
    bucket_id = 'documents'
    and (storage.foldername(name))[1] = 'client-uploads'
    and (storage.foldername(name))[3] = auth.uid()::text
    and public.is_deal_client((storage.foldername(name))[2])
  );

create policy documents_client_delete on storage.objects for delete
  using (
    bucket_id = 'documents'
    and (storage.foldername(name))[1] = 'client-uploads'
    and (storage.foldername(name))[3] = auth.uid()::text
    and public.is_deal_client((storage.foldername(name))[2])
    and exists (select 1 from public.client_uploads u where u.storage_path = name and u.status = 'new')
  );

-- ---------------------------------------------------------------------------
-- Live updates for the team portal and the client page.
-- ---------------------------------------------------------------------------
alter publication supabase_realtime add table public.deals, public.buildings, public.settings, public.client_uploads;
