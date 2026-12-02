-- Access-rule tests. Every check raises an exception on failure, so running
-- this with ON_ERROR_STOP proves each rule or stops at the first broken one.
--
-- People:  team1 (team), alice (client on deal d1), carol (client on d1 too,
--          e.g. a spouse), bob (client on deal d2).

\set ON_ERROR_STOP on

-- ---------- setup (as the database owner) ----------
insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-00000000000a', 'team1@levinkong.test'),
  ('00000000-0000-0000-0000-0000000000a1', 'alice@client.test'),
  ('00000000-0000-0000-0000-0000000000c1', 'carol@client.test'),
  ('00000000-0000-0000-0000-0000000000b1', 'bob@client.test');

-- New logins default to client; promote team1 by hand, as the README says.
do $$ begin
  if (select count(*) from public.profiles where role = 'client') <> 4 then
    raise exception 'FAIL: new users should default to the client role';
  end if;
end $$;
update public.profiles set role = 'team' where id = '00000000-0000-0000-0000-00000000000a';

insert into public.deals (id, data) values
  ('d1', '{"address":"123 Third Avenue","unit":"14B","buildingType":"Condo Sale","stage":"collecting","dueDate":"2026-12-15",
           "agentName":"Agent A",
           "items":[{"id":"r1","category":"Asset & Bank Verification","name":"Bank statements","note":"All pages","status":"missing"},
                    {"id":"r2","category":"Financial & Tax Documents","name":"Tax returns","note":"","status":"received"},
                    {"id":"r3","category":"Reference Letters","name":"Pet records","note":"","status":"na"}],
           "financials":{"assets":[{"label":"SECRET Chase Checking","balance":142500}]},
           "docs":{"doc1":{"name":"secret.pdf","extractedText":"SECRET ACCOUNT 1234"}},
           "buildingProfile":{"fees":[{"name":"Application fee","amount":"$650","method":"Check"}]},
           "application":{"values":{"ssn":"SECRET"}}}'),
  ('d2', '{"address":"565 Broome Street","unit":"24A","stage":"review","items":[{"id":"s1","name":"Other client item","status":"missing"}],
           "financials":{"assets":[{"label":"BOB PRIVATE","balance":999}]}}');
insert into public.settings (key, data) values ('branding', '{"agentName":"Agent A","agentEmail":"agent@levinkong.test","agentPhone":"(212) 555-0194"}');
insert into public.deal_clients (deal_id, user_id) values
  ('d1', '00000000-0000-0000-0000-0000000000a1'),
  ('d1', '00000000-0000-0000-0000-0000000000c1'),
  ('d2', '00000000-0000-0000-0000-0000000000b1');
insert into storage.objects (bucket_id, name, owner) values
  ('documents', 'deals/d1/team-doc.pdf', '00000000-0000-0000-0000-00000000000a'),
  ('documents', 'client-uploads/d2/00000000-0000-0000-0000-0000000000b1/bob.pdf', '00000000-0000-0000-0000-0000000000b1');
insert into public.client_uploads (deal_id, uploaded_by, storage_path, file_name) values
  ('d2', '00000000-0000-0000-0000-0000000000b1', 'client-uploads/d2/00000000-0000-0000-0000-0000000000b1/bob.pdf', 'bob.pdf');

-- Helper: run a statement and require that it is refused.
create function pg_temp.must_fail(stmt text, label text) returns void language plpgsql as $$
begin
  begin
    execute stmt;
  exception when others then
    raise notice 'ok   refused: %', label;
    return;
  end;
  raise exception 'FAIL: should have been refused: %', label;
end $$;
grant execute on function pg_temp.must_fail(text, text) to anon, authenticated;

-- ===================== ALICE (client on d1) =====================
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000a1';

do $$
declare s jsonb; n int;
begin
  -- Cannot read any raw deal, building, setting or other profile.
  select count(*) into n from public.deals;          if n <> 0 then raise exception 'FAIL: client read deals table'; end if;
  select count(*) into n from public.buildings;      if n <> 0 then raise exception 'FAIL: client read buildings'; end if;
  select count(*) into n from public.settings;       if n <> 0 then raise exception 'FAIL: client read settings'; end if;
  select count(*) into n from public.profiles;       if n <> 1 then raise exception 'FAIL: client saw other profiles (%)', n; end if;
  select count(*) into n from public.deal_clients;   if n <> 1 then raise exception 'FAIL: client saw other memberships (%)', n; end if;
  raise notice 'ok   alice cannot read raw deals, buildings, settings, other profiles or memberships';

  -- Her deal list shows only d1.
  select count(*) into n from public.my_client_deals();
  if n <> 1 or (select deal_id from public.my_client_deals()) <> 'd1' then raise exception 'FAIL: my_client_deals wrong'; end if;
  raise notice 'ok   alice sees exactly one deal (d1)';

  -- Her status view has the safe fields and nothing private.
  s := public.client_deal_status('d1');
  if s ->> 'address' <> '123 Third Avenue' then raise exception 'FAIL: status missing address'; end if;
  if jsonb_array_length(s -> 'items') <> 2 then raise exception 'FAIL: N/A items should be hidden (got %)', jsonb_array_length(s -> 'items'); end if;
  if s::text like '%SECRET%' then raise exception 'FAIL: private data leaked into client status: %', s; end if;
  if s ? 'financials' or s ? 'docs' or s ? 'application' then raise exception 'FAIL: private keys present'; end if;
  if s #>> '{fees,0,amount}' <> '$650' then raise exception 'FAIL: fees missing'; end if;
  if s #>> '{agent,email}' <> 'agent@levinkong.test' then raise exception 'FAIL: agent contact missing'; end if;
  raise notice 'ok   alice''s status view has her items and fees, and no financials, document text or form values';

  -- Other people's uploads are invisible.
  select count(*) into n from public.client_uploads;   if n <> 0 then raise exception 'FAIL: alice saw others'' uploads'; end if;
  select count(*) into n from storage.objects;         if n <> 0 then raise exception 'FAIL: alice saw others'' files'; end if;
  raise notice 'ok   alice cannot see team files or bob''s upload';
end $$;

select pg_temp.must_fail($$select public.client_deal_status('d2')$$, 'alice reading bob''s deal status');
select pg_temp.must_fail($$select public.client_deal_status('nope')$$, 'alice reading a deal that does not exist');
select pg_temp.must_fail($$update public.profiles set role = 'team' where id = auth.uid()$$, 'alice promoting herself to team');
select pg_temp.must_fail($$insert into public.deal_clients (deal_id, user_id) values ('d2', auth.uid())$$, 'alice adding herself to bob''s deal');
select pg_temp.must_fail($$insert into public.deals (id, data) values ('x', '{}')$$, 'alice creating a deal');

-- Uploads: only her own deal, her own folder, her own name, status 'new'.
select pg_temp.must_fail($$insert into public.client_uploads (deal_id, storage_path, file_name) values ('d2', 'client-uploads/d2/00000000-0000-0000-0000-0000000000a1/x.pdf', 'x.pdf')$$, 'alice uploading to bob''s deal');
select pg_temp.must_fail($$insert into public.client_uploads (deal_id, storage_path, file_name) values ('d1', 'client-uploads/d1/00000000-0000-0000-0000-0000000000c1/x.pdf', 'x.pdf')$$, 'alice filing into carol''s folder');
select pg_temp.must_fail($$insert into public.client_uploads (deal_id, storage_path, file_name, uploaded_by) values ('d1', 'client-uploads/d1/00000000-0000-0000-0000-0000000000a1/x.pdf', 'x.pdf', '00000000-0000-0000-0000-0000000000c1')$$, 'alice uploading in carol''s name');
select pg_temp.must_fail($$insert into public.client_uploads (deal_id, storage_path, file_name, status) values ('d1', 'client-uploads/d1/00000000-0000-0000-0000-0000000000a1/x.pdf', 'x.pdf', 'imported')$$, 'alice marking her own upload as imported');
select pg_temp.must_fail($$insert into public.client_uploads (deal_id, storage_path, file_name) values ('d1', 'client-uploads/d1/00000000-0000-0000-0000-0000000000a1/../../d2/x.pdf', 'x.pdf')$$, 'alice using ../ in a path');
select pg_temp.must_fail($$insert into storage.objects (bucket_id, name) values ('documents', 'deals/d1/fake.pdf')$$, 'alice writing into team documents');
select pg_temp.must_fail($$insert into storage.objects (bucket_id, name) values ('documents', 'client-uploads/d2/00000000-0000-0000-0000-0000000000a1/x.pdf')$$, 'alice writing a file into bob''s deal');

insert into storage.objects (bucket_id, name) values ('documents', 'client-uploads/d1/00000000-0000-0000-0000-0000000000a1/bank-oct.pdf');
insert into public.client_uploads (deal_id, item_id, storage_path, file_name, mime_type, size_bytes)
  values ('d1', 'r1', 'client-uploads/d1/00000000-0000-0000-0000-0000000000a1/bank-oct.pdf', 'bank-oct.pdf', 'application/pdf', 1000);

do $$
declare n int;
begin
  select count(*) into n from public.client_uploads;  if n <> 1 then raise exception 'FAIL: alice should see her 1 upload (got %)', n; end if;
  select count(*) into n from storage.objects;        if n <> 1 then raise exception 'FAIL: alice should see her 1 file (got %)', n; end if;
  update public.client_uploads set status = 'imported';
  get diagnostics n = row_count;                      if n <> 0 then raise exception 'FAIL: alice changed an upload''s status'; end if;
  raise notice 'ok   alice can upload to her own deal, sees only that file, and cannot change its status';
end $$;

-- ===================== CAROL (also a client on d1) =====================
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000c1';
do $$
declare n int;
begin
  if public.client_deal_status('d1') ->> 'address' <> '123 Third Avenue' then raise exception 'FAIL: carol cannot see d1'; end if;
  select count(*) into n from public.client_uploads;  if n <> 0 then raise exception 'FAIL: carol saw alice''s upload'; end if;
  select count(*) into n from storage.objects;        if n <> 0 then raise exception 'FAIL: carol saw alice''s file'; end if;
  delete from public.client_uploads;
  get diagnostics n = row_count;                      if n <> 0 then raise exception 'FAIL: carol deleted alice''s upload'; end if;
  raise notice 'ok   carol shares the deal status but not alice''s uploads';
end $$;

-- ===================== BOB (client on d2) =====================
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000b1';
select pg_temp.must_fail($$select public.client_deal_status('d1')$$, 'bob reading alice''s deal status');
do $$
declare n int;
begin
  select count(*) into n from public.my_client_deals(); if n <> 1 then raise exception 'FAIL: bob deal list'; end if;
  select count(*) into n from public.client_uploads;   if n <> 1 then raise exception 'FAIL: bob should see only his upload (got %)', n; end if;
  raise notice 'ok   bob sees only his own deal and upload';
end $$;

-- ===================== SIGNED OUT (anon) =====================
reset request.jwt.claim.sub;
set role anon;
select pg_temp.must_fail($$select count(*) from public.deals$$, 'signed-out visitor reading deals');
select pg_temp.must_fail($$select count(*) from public.client_uploads$$, 'signed-out visitor reading uploads');
select pg_temp.must_fail($$select public.client_deal_status('d1')$$, 'signed-out visitor reading a status');
select pg_temp.must_fail($$select * from public.my_client_deals()$$, 'signed-out visitor listing deals');
do $$
declare n int;
begin
  select count(*) into n from storage.objects; if n <> 0 then raise exception 'FAIL: signed-out visitor saw files'; end if;
  raise notice 'ok   signed-out visitors see nothing';
end $$;

-- ===================== TEAM =====================
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';
do $$
declare n int;
begin
  select count(*) into n from public.deals;           if n <> 2 then raise exception 'FAIL: team should see 2 deals'; end if;
  select count(*) into n from public.client_uploads;  if n <> 2 then raise exception 'FAIL: team should see all uploads'; end if;
  select count(*) into n from storage.objects;        if n <> 3 then raise exception 'FAIL: team should see all files'; end if;
  select count(*) into n from public.profiles;        if n <> 4 then raise exception 'FAIL: team should see all profiles'; end if;
  update public.client_uploads set status = 'imported', imported_doc_id = 'doc_x' where file_name = 'bank-oct.pdf';
  get diagnostics n = row_count;                      if n <> 1 then raise exception 'FAIL: team could not mark an upload imported'; end if;
  insert into public.deals (id, data) values ('d3', '{"address":"New deal"}');
  insert into public.deal_clients (deal_id, user_id) values ('d3', '00000000-0000-0000-0000-0000000000b1');
  raise notice 'ok   team sees and manages every deal, upload and file';
end $$;

-- After the team files it, alice can no longer withdraw it.
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000a1';
do $$
declare n int;
begin
  delete from public.client_uploads;
  get diagnostics n = row_count; if n <> 0 then raise exception 'FAIL: alice deleted an upload already filed'; end if;
  raise notice 'ok   alice cannot withdraw an upload once the team has filed it';
end $$;

reset role;
\echo ALL ACCESS-RULE TESTS PASSED
