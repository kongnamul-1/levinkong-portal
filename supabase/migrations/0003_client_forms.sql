-- Documents and forms the team sends to clients.
--
--   kind 'document' : a file for the client to read or download (house rules,
--                     instructions, a form to print and sign by hand).
--   kind 'form'     : a PDF the client completes online. The team decides
--                     which questions the client sees (`fields`) and can
--                     pre-fill answers it already knows (`prefill`). The
--                     client's answers are kept per person, and the finished
--                     PDF is filed as a normal client upload for review.
--
-- Each item goes only to the clients the team picks (client_form_recipients),
-- so two clients on the same deal never see each other's forms or answers
-- unless the team sends the same form to both, and even then each person's
-- answers stay private to them and the team.
--
-- Everything in client_forms is client-facing by design: never put internal
-- notes there.

create table public.client_forms (
  id            uuid primary key default gen_random_uuid(),
  deal_id       text not null references public.deals (id) on delete cascade,
  item_id       text,                          -- checklist item this fulfils, if any
  kind          text not null default 'document' check (kind in ('document', 'form')),
  title         text not null,
  instructions  text not null default '',
  storage_path  text not null,                 -- client-shares/<deal>/<form id>/<file>
  file_name     text not null,
  is_fillable   boolean not null default false, -- true: real PDF form fields; false: text written next to labels
  fields        jsonb not null default '[]'::jsonb, -- [{name,label,type,options,page,x,y,size,required,help}]
  prefill       jsonb not null default '{}'::jsonb, -- {field name: value} the team already knows
  status        text not null default 'sent' check (status in ('sent', 'completed', 'withdrawn')),
  created_by    uuid references auth.users (id) on delete set null,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  constraint client_forms_path check (
    storage_path like ('client-shares/' || deal_id || '/' || id::text || '/%') and storage_path not like '%..%')
);
create index client_forms_deal_idx on public.client_forms (deal_id);

create table public.client_form_recipients (
  form_id  uuid not null references public.client_forms (id) on delete cascade,
  user_id  uuid not null references auth.users (id) on delete cascade,
  primary key (form_id, user_id)
);
create index client_form_recipients_user_idx on public.client_form_recipients (user_id);

create table public.client_form_responses (
  form_id       uuid not null references public.client_forms (id) on delete cascade,
  user_id       uuid not null default auth.uid() references auth.users (id) on delete cascade,
  answers       jsonb not null default '{}'::jsonb,
  submitted_at  timestamptz,
  upload_id     uuid references public.client_uploads (id) on delete set null,
  updated_at    timestamptz not null default now(),
  primary key (form_id, user_id)
);

-- Is the signed-in person a current recipient of this form, still on its deal,
-- and is the form still open?
create or replace function public.is_form_recipient(p_form_id uuid, p_open_only boolean default false)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.client_form_recipients r
    join public.client_forms f on f.id = r.form_id
    where r.form_id = p_form_id
      and r.user_id = auth.uid()
      and f.status <> 'withdrawn'
      and (not p_open_only or f.status = 'sent')
      and public.is_deal_client(f.deal_id)
  );
$$;

-- An upload a client links to their response must be their own, on the same deal.
create or replace function public.own_upload_for_form(p_upload_id uuid, p_form_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select p_upload_id is null or exists (
    select 1 from public.client_uploads u
    join public.client_forms f on f.id = p_form_id
    where u.id = p_upload_id and u.uploaded_by = auth.uid() and u.deal_id = f.deal_id
  );
$$;

alter table public.client_forms           enable row level security;
alter table public.client_form_recipients enable row level security;
alter table public.client_form_responses  enable row level security;

create policy client_forms_team on public.client_forms for all using (public.is_team()) with check (public.is_team());
create policy client_forms_recipient on public.client_forms for select using (public.is_form_recipient(id));

create policy form_recipients_team on public.client_form_recipients for all using (public.is_team()) with check (public.is_team());
create policy form_recipients_own on public.client_form_recipients for select
  using (user_id = auth.uid() and public.is_form_recipient(form_id));

create policy form_responses_team on public.client_form_responses for all using (public.is_team()) with check (public.is_team());
create policy form_responses_own_select on public.client_form_responses for select
  using (user_id = auth.uid() and public.is_form_recipient(form_id));
create policy form_responses_own_insert on public.client_form_responses for insert
  with check (user_id = auth.uid() and public.is_form_recipient(form_id, true) and public.own_upload_for_form(upload_id, form_id));
create policy form_responses_own_update on public.client_form_responses for update
  using (user_id = auth.uid() and public.is_form_recipient(form_id, true))
  with check (user_id = auth.uid() and public.is_form_recipient(form_id, true) and public.own_upload_for_form(upload_id, form_id));

revoke all on public.client_forms, public.client_form_recipients, public.client_form_responses from anon;
grant select, insert, update, delete on public.client_forms, public.client_form_recipients, public.client_form_responses to authenticated;
grant all on public.client_forms, public.client_form_recipients, public.client_form_responses to service_role;
-- Clients may write only their answers, submission time and linked upload.
revoke insert, update on public.client_form_responses from authenticated;
grant insert (form_id, answers, submitted_at, upload_id) on public.client_form_responses to authenticated;
grant update (answers, submitted_at, upload_id, updated_at) on public.client_form_responses to authenticated;

grant execute on function public.is_form_recipient(uuid, boolean) to anon, authenticated, service_role;
grant execute on function public.own_upload_for_form(uuid, uuid) to anon, authenticated, service_role;

-- Files the team shares: client-shares/<deal>/<form id>/<file>. A client can
-- read a file only if it is the file of a form sent to them.
create or replace function public.can_read_shared_file(p_name text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.client_forms f
    where f.storage_path = p_name
      and f.storage_path like 'client-shares/%'
      and public.is_form_recipient(f.id)
  );
$$;
grant execute on function public.can_read_shared_file(text) to anon, authenticated, service_role;

create policy documents_client_shares_select on storage.objects for select
  using (bucket_id = 'documents' and (storage.foldername(name))[1] = 'client-shares' and public.can_read_shared_file(name));

alter publication supabase_realtime add table public.client_forms, public.client_form_responses;
