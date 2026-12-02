-- Live access-rule check. Paste into the Supabase SQL Editor and click Run.
--
-- It creates four temporary people (a team member; Alice and Carol, both
-- clients on deal 1; Bob, a client on deal 2), acts as each of them in turn,
-- and then UNDOES EVERYTHING it created, so nothing is saved.
--
-- Result: a table listing every check. The last row says either
-- "ALL CHECKS PASSED" or which check failed.

create temp table if not exists lk_results (n serial, result text);
truncate lk_results;

create or replace function pg_temp.chk(cond boolean, label text) returns text language plpgsql as $$
begin
  if cond is not true then raise exception 'FAIL: %', label; end if;
  return label;
end $$;

create or replace function pg_temp.must_fail(stmt text, label text) returns text language plpgsql as $$
begin
  begin
    execute stmt;
  exception when others then
    return label;
  end;
  raise exception 'FAIL: should have been refused: %', label;
end $$;

create or replace function pg_temp.act_as(uid text) returns void language plpgsql as $$
begin
  if uid is null then
    perform set_config('request.jwt.claim.sub', '', true);
    perform set_config('request.jwt.claims', '', true);
    perform set_config('role', 'anon', true);
  else
    perform set_config('request.jwt.claim.sub', uid, true);
    perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
    perform set_config('role', 'authenticated', true);
  end if;
end $$;

create or replace function pg_temp.try_file_delete() returns int language plpgsql as $$
declare n int;
begin
  delete from storage.objects;
  get diagnostics n = row_count;
  return n;
exception when others then
  -- Supabase blocks direct SQL deletes of stored files for everyone; that is
  -- also a refusal. Any other error is a real problem and is reported.
  if sqlerrm ilike '%direct delet%' then return -1; end if;
  raise;
end $$;

grant execute on function pg_temp.chk(boolean, text), pg_temp.must_fail(text, text), pg_temp.act_as(text),
  pg_temp.try_file_delete() to anon, authenticated;

do $test$
declare
  team  constant text := '1c0e57a0-0000-4000-8000-00000000000a';
  alice constant text := '1c0e57a0-0000-4000-8000-0000000000a1';
  carol constant text := '1c0e57a0-0000-4000-8000-0000000000c1';
  bob   constant text := '1c0e57a0-0000-4000-8000-0000000000b1';
  f1    constant uuid := '1c0e57a0-0000-4000-8000-0000000000f1';
  f2    constant uuid := '1c0e57a0-0000-4000-8000-0000000000f2';
  f3    constant uuid := '1c0e57a0-0000-4000-8000-0000000000f3';
  bob_up uuid;
  ok text[] := '{}';
  outcome text;
  s jsonb;
  n int;
begin
  begin  -- everything in this block is rolled back at the end
    -- ---------- setup ----------
    -- Let the file-delete rules be exercised directly (undone with everything else).
    perform set_config('storage.allow_delete_query', 'true', true);
    insert into auth.users (id, email) values
      (team::uuid,  'lktest-team@example.com'),
      (alice::uuid, 'lktest-alice@example.com'),
      (carol::uuid, 'lktest-carol@example.com'),
      (bob::uuid,   'lktest-bob@example.com');
    select count(*) into n from public.profiles where email like 'lktest-%' and role = 'client';
    ok := ok || pg_temp.chk(n = 4, 'Every new login starts as a client');
    update public.profiles set role = 'team' where id = team::uuid;

    insert into public.deals (id, data) values
      ('lktest-d1', '{"address":"123 Test Avenue","unit":"14B","stage":"collecting","dueDate":"2027-01-15",
         "items":[{"id":"r1","category":"Bank","name":"Bank statements","note":"All pages","status":"missing"},
                  {"id":"r2","category":"Tax","name":"Tax returns","status":"received"},
                  {"id":"r3","category":"Other","name":"Pet records","status":"na"}],
         "financials":{"assets":[{"label":"SECRET Chase Checking","balance":142500}]},
         "docs":{"doc1":{"name":"secret.pdf","extractedText":"SECRET ACCOUNT 1234"}},
         "buildingProfile":{"fees":[{"name":"Application fee","amount":"$650","method":"Check"}]},
         "application":{"values":{"ssn":"SECRET"}}}'),
      ('lktest-d2', '{"address":"565 Test Street","unit":"24A","stage":"review",
         "items":[{"id":"s1","name":"Other client item","status":"missing"}],
         "financials":{"assets":[{"label":"BOB SECRET","balance":999}]}}');
    insert into public.deal_clients (deal_id, user_id) values
      ('lktest-d1', alice::uuid), ('lktest-d1', carol::uuid), ('lktest-d2', bob::uuid);
    insert into storage.objects (bucket_id, name) values
      ('documents', 'deals/lktest-d1/team-doc.pdf'),
      ('documents', 'client-uploads/lktest-d2/' || bob || '/bob.pdf');
    insert into public.client_uploads (deal_id, uploaded_by, storage_path, file_name) values
      ('lktest-d2', bob::uuid, 'client-uploads/lktest-d2/' || bob || '/bob.pdf', 'bob.pdf');

    -- ---------- ALICE (client on deal 1) ----------
    perform pg_temp.act_as(alice);
    ok := ok || pg_temp.chk(auth.uid()::text = alice, 'Test is acting as Alice');
    select count(*) into n from public.deals;        ok := ok || pg_temp.chk(n = 0, 'Alice cannot read the deals table');
    select count(*) into n from public.buildings;    ok := ok || pg_temp.chk(n = 0, 'Alice cannot read building templates');
    select count(*) into n from public.settings;     ok := ok || pg_temp.chk(n = 0, 'Alice cannot read settings');
    select count(*) into n from public.profiles;     ok := ok || pg_temp.chk(n = 1, 'Alice sees only her own profile');
    select count(*) into n from public.deal_clients; ok := ok || pg_temp.chk(n = 1, 'Alice sees only her own deal membership');
    ok := ok || pg_temp.chk((select array_agg(deal_id) from public.my_client_deals()) = array['lktest-d1'],
                            'Alice''s deal list shows deal 1 only');

    s := public.client_deal_status('lktest-d1');
    ok := ok || pg_temp.chk(s ->> 'address' = '123 Test Avenue', 'Alice can open her deal''s status');
    ok := ok || pg_temp.chk(s::text not like '%SECRET%' and not (s ? 'financials' or s ? 'docs' or s ? 'application'),
                            'Her status view has no financials, document text or form values');
    ok := ok || pg_temp.chk(jsonb_array_length(s -> 'items') = 2, 'Items marked N/A are hidden from her');
    ok := ok || pg_temp.chk(s #>> '{fees,0,amount}' = '$650', 'Her status view shows building fees');
    select count(*) into n from public.client_uploads; ok := ok || pg_temp.chk(n = 0, 'Alice cannot see Bob''s upload record');
    select count(*) into n from storage.objects;       ok := ok || pg_temp.chk(n = 0, 'Alice cannot see team files or Bob''s file');

    ok := ok || pg_temp.must_fail($$select public.client_deal_status('lktest-d2')$$, 'Alice cannot open Bob''s deal');
    ok := ok || pg_temp.must_fail($$update public.profiles set role = 'team' where id = auth.uid()$$, 'Alice cannot make herself a team member');
    ok := ok || pg_temp.must_fail($$insert into public.deal_clients (deal_id, user_id) values ('lktest-d2', auth.uid())$$, 'Alice cannot add herself to Bob''s deal');
    ok := ok || pg_temp.must_fail($$insert into public.deals (id, data) values ('lktest-x', '{}')$$, 'Alice cannot create a deal');
    update public.deals set data = '{}';
    get diagnostics n = row_count;  ok := ok || pg_temp.chk(n = 0, 'Alice cannot edit any deal');
    update public.profiles set full_name = 'Alice Test' where id = alice::uuid;
    get diagnostics n = row_count;  ok := ok || pg_temp.chk(n = 1, 'Alice can update her own name');

    ok := ok || pg_temp.must_fail(format($$insert into public.client_uploads (deal_id, storage_path, file_name) values ('lktest-d2', 'client-uploads/lktest-d2/%s/x.pdf', 'x.pdf')$$, alice), 'Alice cannot file an upload on Bob''s deal');
    ok := ok || pg_temp.must_fail(format($$insert into public.client_uploads (deal_id, storage_path, file_name) values ('lktest-d1', 'client-uploads/lktest-d1/%s/x.pdf', 'x.pdf')$$, carol), 'Alice cannot file into Carol''s folder');
    ok := ok || pg_temp.must_fail(format($$insert into public.client_uploads (deal_id, storage_path, file_name, uploaded_by) values ('lktest-d1', 'client-uploads/lktest-d1/%s/x.pdf', 'x.pdf', %L)$$, alice, carol), 'Alice cannot upload in Carol''s name');
    ok := ok || pg_temp.must_fail(format($$insert into public.client_uploads (deal_id, storage_path, file_name, status) values ('lktest-d1', 'client-uploads/lktest-d1/%s/x.pdf', 'x.pdf', 'imported')$$, alice), 'Alice cannot mark her own upload as filed');
    ok := ok || pg_temp.must_fail(format($$insert into public.client_uploads (deal_id, storage_path, file_name) values ('lktest-d1', 'client-uploads/lktest-d1/%s/../../lktest-d2/x.pdf', 'x.pdf')$$, alice), 'Alice cannot use ../ to escape her folder');
    ok := ok || pg_temp.must_fail($$insert into storage.objects (bucket_id, name) values ('documents', 'deals/lktest-d1/fake.pdf')$$, 'Alice cannot put a file in the team''s documents');
    ok := ok || pg_temp.must_fail(format($$insert into storage.objects (bucket_id, name) values ('documents', 'client-uploads/lktest-d2/%s/x.pdf')$$, alice), 'Alice cannot put a file in Bob''s deal');
    ok := ok || pg_temp.must_fail(format($$insert into storage.objects (bucket_id, name) values ('documents', 'client-uploads/lktest-d1/%s/x.pdf')$$, carol), 'Alice cannot put a file in Carol''s folder');

    insert into storage.objects (bucket_id, name) values ('documents', 'client-uploads/lktest-d1/' || alice || '/bank-oct.pdf');
    insert into public.client_uploads (deal_id, item_id, storage_path, file_name)
      values ('lktest-d1', 'r1', 'client-uploads/lktest-d1/' || alice || '/bank-oct.pdf', 'bank-oct.pdf');
    ok := array_append(ok, 'Alice can upload a file to her own deal');
    select count(*) into n from public.client_uploads; ok := ok || pg_temp.chk(n = 1, 'Alice sees her own upload');
    select count(*) into n from storage.objects;       ok := ok || pg_temp.chk(n = 1, 'Alice sees her own file');
    update public.client_uploads set status = 'imported';
    get diagnostics n = row_count;  ok := ok || pg_temp.chk(n = 0, 'Alice cannot change her upload''s status');

    -- ---------- CAROL (also a client on deal 1, e.g. a spouse) ----------
    perform pg_temp.act_as(carol);
    ok := ok || pg_temp.chk(public.client_deal_status('lktest-d1') ->> 'address' = '123 Test Avenue', 'Carol can open the shared deal''s status');
    select count(*) into n from public.client_uploads; ok := ok || pg_temp.chk(n = 0, 'Carol cannot see Alice''s upload record');
    select count(*) into n from storage.objects;       ok := ok || pg_temp.chk(n = 0, 'Carol cannot see or download Alice''s file');
    delete from public.client_uploads;
    get diagnostics n = row_count;  ok := ok || pg_temp.chk(n = 0, 'Carol cannot delete Alice''s upload');
    n := pg_temp.try_file_delete();  ok := ok || pg_temp.chk(n <= 0, 'Carol cannot delete Alice''s file' || case when n < 0 then ' (blocked by Supabase)' else '' end);

    -- ---------- BOB (client on deal 2) ----------
    perform pg_temp.act_as(bob);
    ok := ok || pg_temp.must_fail($$select public.client_deal_status('lktest-d1')$$, 'Bob cannot open Alice''s deal');
    ok := ok || pg_temp.chk((select array_agg(deal_id) from public.my_client_deals()) = array['lktest-d2'], 'Bob''s deal list shows deal 2 only');
    select count(*) into n from public.client_uploads; ok := ok || pg_temp.chk(n = 1, 'Bob sees only his own upload');
    select count(*) into n from storage.objects;       ok := ok || pg_temp.chk(n = 1, 'Bob sees only his own file');

    -- ---------- SIGNED-OUT VISITOR ----------
    perform pg_temp.act_as(null);
    ok := ok || pg_temp.must_fail($$select count(*) from public.deals$$, 'Signed-out visitor cannot read deals');
    ok := ok || pg_temp.must_fail($$select count(*) from public.profiles$$, 'Signed-out visitor cannot read profiles');
    ok := ok || pg_temp.must_fail($$select count(*) from public.client_uploads$$, 'Signed-out visitor cannot read uploads');
    ok := ok || pg_temp.must_fail($$select public.client_deal_status('lktest-d1')$$, 'Signed-out visitor cannot open a deal status');
    ok := ok || pg_temp.must_fail($$select * from public.my_client_deals()$$, 'Signed-out visitor cannot list deals');
    select count(*) into n from storage.objects;       ok := ok || pg_temp.chk(n = 0, 'Signed-out visitor sees no files');

    -- ---------- TEAM ----------
    perform pg_temp.act_as(team);
    select count(*) into n from public.deals where id like 'lktest-%';            ok := ok || pg_temp.chk(n = 2, 'Team sees every deal');
    select count(*) into n from public.profiles where email like 'lktest-%';      ok := ok || pg_temp.chk(n = 4, 'Team sees every profile');
    select count(*) into n from public.client_uploads where deal_id like 'lktest-%'; ok := ok || pg_temp.chk(n = 2, 'Team sees every client upload');
    select count(*) into n from storage.objects where name like '%lktest-%';      ok := ok || pg_temp.chk(n = 3, 'Team sees every file');
    update public.client_uploads set status = 'imported', imported_doc_id = 'doc_x' where file_name = 'bank-oct.pdf';
    get diagnostics n = row_count;  ok := ok || pg_temp.chk(n = 1, 'Team can mark a client upload as filed');
    insert into public.deals (id, data) values ('lktest-d3', '{"address":"New deal"}');
    insert into public.deal_clients (deal_id, user_id) values ('lktest-d3', bob::uuid);
    ok := array_append(ok, 'Team can create deals and invite clients to them');

    -- ---------- ALICE again: a filed upload can't be withdrawn ----------
    perform pg_temp.act_as(alice);
    delete from public.client_uploads;
    get diagnostics n = row_count;  ok := ok || pg_temp.chk(n = 0, 'Alice cannot withdraw an upload once filed');
    n := pg_temp.try_file_delete();  ok := ok || pg_temp.chk(n <= 0, 'Alice cannot delete a file once filed' || case when n < 0 then ' (blocked by Supabase)' else '' end);

    -- ---------- DOCUMENTS AND FORMS sent to clients ----------
    perform pg_temp.act_as(team);
    select id into bob_up from public.client_uploads where file_name = 'bob.pdf';
    insert into public.client_forms (id, deal_id, item_id, kind, title, storage_path, file_name, is_fillable, fields, prefill) values
      (f1, 'lktest-d1', 'r1', 'form', 'Application (Alice only)', 'client-shares/lktest-d1/' || f1 || '/app.pdf', 'app.pdf', true,
       '[{"name":"ssn","label":"SSN","type":"text"}]', '{"address":"123 Test Avenue"}'),
      (f2, 'lktest-d1', null, 'document', 'House rules (Alice and Carol)', 'client-shares/lktest-d1/' || f2 || '/rules.pdf', 'rules.pdf', false, '[]', '{}'),
      (f3, 'lktest-d2', null, 'form', 'Bob''s form', 'client-shares/lktest-d2/' || f3 || '/bob.pdf', 'bob.pdf', true, '[]', '{}');
    insert into public.client_form_recipients (form_id, user_id) values
      (f1, alice::uuid), (f2, alice::uuid), (f2, carol::uuid), (f3, bob::uuid);
    insert into storage.objects (bucket_id, name) values
      ('documents', 'client-shares/lktest-d1/' || f1 || '/app.pdf'),
      ('documents', 'client-shares/lktest-d1/' || f2 || '/rules.pdf'),
      ('documents', 'client-shares/lktest-d2/' || f3 || '/bob.pdf');
    ok := array_append(ok, 'Team can send forms and documents to chosen clients');
    ok := ok || pg_temp.must_fail($$insert into public.client_forms (deal_id, title, storage_path, file_name) values ('lktest-d1', 'x', 'client-uploads/lktest-d1/x.pdf', 'x.pdf')$$,
                                  'A shared file must live in its own client-shares folder');

    perform pg_temp.act_as(alice);
    select count(*) into n from public.client_forms;  ok := ok || pg_temp.chk(n = 2, 'Alice sees the 2 items sent to her');
    select count(*) into n from storage.objects where name like 'client-shares/%';  ok := ok || pg_temp.chk(n = 2, 'Alice can open only the files sent to her');
    insert into public.client_form_responses (form_id, answers) values (f1, '{"ssn":"123-45-6789"}');
    update public.client_form_responses set answers = '{"ssn":"123-45-6780"}', submitted_at = now() where form_id = f1;
    get diagnostics n = row_count;  ok := ok || pg_temp.chk(n = 1, 'Alice can save and submit her answers');
    ok := ok || pg_temp.must_fail(format('insert into public.client_form_responses (form_id, answers) values (%L, ''{}'')', f3), 'Alice cannot answer Bob''s form');
    ok := ok || pg_temp.must_fail(format('insert into public.client_form_responses (form_id, user_id, answers) values (%L, %L, ''{}'')', f2, carol), 'Alice cannot answer in Carol''s name');
    ok := ok || pg_temp.must_fail(format('insert into public.client_form_recipients (form_id, user_id) values (%L, auth.uid())', f3), 'Alice cannot add herself to Bob''s form');
    ok := ok || pg_temp.must_fail(format('update public.client_form_responses set upload_id = %L', bob_up), 'Alice cannot attach Bob''s upload to her answers');
    update public.client_forms set title = 'changed';
    get diagnostics n = row_count;  ok := ok || pg_temp.chk(n = 0, 'Alice cannot edit a form');

    perform pg_temp.act_as(carol);
    select count(*) into n from public.client_forms;           ok := ok || pg_temp.chk(n = 1, 'Carol (same deal) sees only what was sent to her');
    select count(*) into n from public.client_form_responses;  ok := ok || pg_temp.chk(n = 0, 'Carol cannot see Alice''s answers');
    select count(*) into n from storage.objects where name like 'client-shares/%';  ok := ok || pg_temp.chk(n = 1, 'Carol cannot open the form sent only to Alice');

    perform pg_temp.act_as(bob);
    select count(*) into n from public.client_forms;  ok := ok || pg_temp.chk(n = 1, 'Bob sees only his own form');
    select count(*) into n from storage.objects where name like 'client-shares/lktest-d1/%';  ok := ok || pg_temp.chk(n = 0, 'Bob cannot open deal 1''s shared files');

    perform pg_temp.act_as(null);
    ok := ok || pg_temp.must_fail($$select count(*) from public.client_forms$$, 'Signed-out visitor cannot read forms');
    ok := ok || pg_temp.must_fail($$select count(*) from public.client_form_responses$$, 'Signed-out visitor cannot read answers');

    perform pg_temp.act_as(team);
    select count(*) into n from public.client_form_responses where form_id = f1;  ok := ok || pg_temp.chk(n = 1, 'Team sees client answers');
    update public.client_forms set status = 'completed' where id = f1;
    update public.client_forms set status = 'withdrawn' where id = f2;

    perform pg_temp.act_as(alice);
    update public.client_form_responses set answers = '{"ssn":"changed"}';
    get diagnostics n = row_count;  ok := ok || pg_temp.chk(n = 0, 'Answers are locked once the team completes a form');
    select count(*) into n from storage.objects where name like '%rules.pdf';  ok := ok || pg_temp.chk(n = 0, 'A withdrawn document disappears for the client');

    raise exception 'LKTEST_DONE';
  exception when others then
    outcome := case when sqlerrm = 'LKTEST_DONE' then 'ALL ' || cardinality(ok) || ' CHECKS PASSED (test data removed)'
                    else sqlerrm || '   (test data removed)' end;
  end;
  -- Back to the editor's own role; everything above has been undone.
  insert into lk_results (result) select unnest(ok);
  insert into lk_results (result) values (outcome);
end
$test$;

select n as "#", result from lk_results order by n;
